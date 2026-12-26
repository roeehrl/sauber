import Foundation
import SauberCore

/// What a preview answered with: exactly these things, as they were then. Running it needs
/// its id, so nothing is removed that was not listed before.
struct AgentPlan {
    enum Work {
        case clean(junk: Set<String>, developer: [String: DeveloperSelection], files: Set<String>)
        case uninstall([(id: String, parts: Set<String>)])
        case reset(id: String, parts: Set<String>)
        case leftovers([String])
        case traces(Set<String>)
        case emptyTrash(TrashStatus)
    }

    let id: String
    let made: Date
    let work: Work
    /// What the things looked like. If they look different now, the plan is no longer true.
    let fingerprint: String

    /// The command that runs a plan of this kind.
    var command: String {
        switch work {
        case .clean: "clean.run"
        case .uninstall: "apps.uninstall"
        case .reset: "apps.reset"
        case .leftovers: "apps.remove_leftovers"
        case .traces: "protection.clear_traces"
        case .emptyTrash: "trash.empty"
        }
    }

    static let lifetime: TimeInterval = 600
}

/// The previews that can still be run.
final class AgentPlans {
    private var plans: [AgentPlan] = []
    private var count = 0
    private let app: AppModel
    /// The time, replaced by tests.
    var now: () -> Date = { Date() }

    init(app: AppModel) {
        self.app = app
    }

    func make(_ work: AgentPlan.Work) throws(AgentRefusal) -> AgentPlan {
        guard let fingerprint = fingerprint(work) else {
            throw .notFound("Some of it is no longer listed. Look at the findings again.")
        }
        count += 1
        // The random part keeps a number from an earlier launch from meaning something else now.
        let plan = AgentPlan(
            id: "plan-\(count)-\(String(UInt32.random(in: .min ... .max), radix: 36))", made: now(), work: work, fingerprint: fingerprint)
        plans.append(plan)
        if plans.count > 40 { plans.removeFirst() }
        return plan
    }

    /// Takes a plan out to run it. Each can be run once.
    func take(_ id: String, for command: String) throws(AgentRefusal) -> AgentPlan {
        guard let index = plans.firstIndex(where: { $0.id == id }) else {
            throw .init(.stalePlan, "There is no plan \"\(id)\". Plans are used once and forgotten when Sauber closes. Make a new preview.")
        }
        let plan = plans[index]
        guard plan.command == command else {
            throw .badRequest("\(id) is a plan for \(plan.command), not for \(command).")
        }
        plans.remove(at: index)
        guard now().timeIntervalSince(plan.made) < AgentPlan.lifetime else {
            throw .init(.stalePlan, "The plan is more than ten minutes old. Make a new preview.")
        }
        guard fingerprint(plan.work) == plan.fingerprint else {
            throw .init(.stalePlan, "What the plan lists has changed since. Nothing was removed. Make a new preview.")
        }
        return plan
    }

    /// The things of a plan as they are listed now, in a form that can be compared. Nil when
    /// one is gone.
    private func fingerprint(_ work: AgentPlan.Work) -> String? {
        var lines: [String] = []
        func note(_ id: String, _ bytes: Int64, _ paths: [URL]) {
            lines.append("\(id)\u{1}\(bytes)\u{1}" + paths.map(\.path).sorted().joined(separator: "\u{1}"))
        }
        switch work {
        case .clean(let junk, let developer, let files):
            let items = (app.systemJunk.report?.items ?? []).filter { junk.contains($0.id) && $0.isCleanable }
            let rows = (app.developer.report?.rows ?? []).filter { developer[$0.id] != nil && $0.blocked == nil }
            let big = app.largeFiles.files.filter { files.contains($0.id) }
            guard items.count == junk.count, rows.count == developer.count, big.count == files.count else { return nil }
            for item in items { note(item.id, item.bytes, item.paths) }
            for row in rows {
                let parts = row.parts(developer[row.id] ?? .nothing)
                for part in parts { note(part.id, part.bytes, part.paths) }
            }
            for file in big { note(file.id, file.bytes, [file.url]) }
            lines.append(app.settings.value.cacheRemoval.rawValue)
        case .uninstall(let wanted):
            for item in wanted {
                guard let found = app.applications.report?.app(item.id), found.isRemovable else { return nil }
                for part in found.parts where item.parts.contains(part.id) { note(part.id, part.bytes, part.paths) }
            }
        case .reset(let id, let parts):
            guard let found = app.applications.report?.app(id), found.isRemovable else { return nil }
            for part in found.parts where parts.contains(part.id) { note(part.id, part.bytes, part.paths) }
        case .leftovers(let ids):
            let found = app.applications.leftovers.filter { ids.contains($0.id) }
            guard found.count == Set(ids).count else { return nil }
            for item in found { note(item.id, item.bytes, item.places.map(\.url)) }
        case .traces(let ids):
            let found = app.protection.clearableTraces.filter { ids.contains($0.id) }
            guard found.count == ids.count else { return nil }
            for trace in found { note(trace.id, trace.bytes ?? 0, trace.files + trace.folders) }
        case .emptyTrash(let seen):
            // Emptying looks into the Trash once more itself and compares.
            return "\(seen.items) \(seen.bytes)"
        }
        return lines.sorted().joined(separator: "\n")
    }
}
