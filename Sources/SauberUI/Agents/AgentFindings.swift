import Foundation
import SauberCore

/// Something a scan found, in the one form agents get it in, whichever section it is from.
struct AgentFinding {
    /// "systemJunk:logs/com.example": the section, and the row's own ID.
    var id: String
    var section: SectionID
    var title: String
    var kind: String
    var bytes: Int64
    /// Sauber would remove it by itself: it is rebuilt or downloaded again when needed.
    var isSafe: Bool
    var holdsData = false
    /// Why it cannot be removed.
    var blocked: String?
    var modified: Date?
    var why = ""
    var whatHappens = ""
    var paths: [String] = []
    /// For Developer: how much of it has not been used for a while.
    var staleBytes: Int64?
    var goesToTrash = false
    var openApps: [String] = []

    /// The row's identifier on its screen.
    var row: String { AgentFinding.parts(id)?.row ?? id }

    static func parts(_ id: String) -> (section: SectionID, row: String)? {
        guard let colon = id.firstIndex(of: ":"), let section = SectionID(rawValue: String(id[..<colon])) else { return nil }
        return (section, String(id[id.index(after: colon)...]))
    }

    static func id(_ section: SectionID, _ row: String) -> String { "\(section.rawValue):\(row)" }

    func json(_ units: ByteUnits) -> JSON {
        .fields([
            "id": .string(id), "section": .string(section.rawValue), "title": .string(title), "kind": .text(kind),
            "bytes": .int(bytes), "size": .string(ByteFormat.string(bytes, units: units)),
            "safe": .bool(isSafe), "holds_data": holdsData ? true : nil, "cannot_be_removed": .text(blocked),
            "old_bytes": staleBytes.map { .int($0) }, "modified": .date(modified),
        ])
    }

    /// Everything there is to say about it.
    func fullJSON(_ units: ByteUnits) -> JSON {
        json(units).adding(JSON.fields([
            "why": .text(why), "what_removing_does": .text(whatHappens), "goes_to": .string(goesToTrash ? "the Trash" : "deleted"),
            "paths": .strings(paths.prefix(20)), "more_paths": paths.count > 20 ? .count(paths.count - 20) : nil,
            "close_first": openApps.isEmpty ? nil : .strings(openApps),
        ]).object ?? [:])
    }
}

extension AppModel {
    /// What can be cleaned: Developer, System Junk and Large & Old Files.
    var agentFindings: [AgentFinding] { junkFindings + developerFindings + fileFindings }

    var junkFindings: [AgentFinding] {
        let removal = settings.value.cacheRemoval
        return (systemJunk.report?.items ?? []).map { item in
            AgentFinding(
                id: AgentFinding.id(.systemJunk, item.id), section: .systemJunk, title: item.title, kind: item.kind.title,
                bytes: item.bytes, isSafe: item.selected && item.isCleanable, blocked: item.blocked, modified: item.modified,
                why: [item.what, item.why, item.evidence].filter { !$0.isEmpty }.joined(separator: " "),
                whatHappens: item.whatHappens(cachesGoTo: removal), paths: item.paths.map(\.path),
                goesToTrash: removal == .trash && item.source == .files, openApps: item.requiresClosedApps.filter(context.env.isRunning))
        }
    }

    var developerFindings: [AgentFinding] {
        guard let report = developer.report else { return [] }
        let removal = settings.value.cacheRemoval
        return report.groups.flatMap { group in
            group.rows.map { row in
                AgentFinding(
                    id: AgentFinding.id(.developer, row.id), section: .developer, title: row.title, kind: group.title,
                    bytes: row.totalBytes, isSafe: row.blocked == nil && row.defaultSelection(scope: report.scope) != .nothing,
                    holdsData: row.holdsData, blocked: row.blocked, modified: row.parts.compactMap(\.modified).max(),
                    why: [row.detail, row.why, row.evidence].filter { !$0.isEmpty }.joined(separator: " "),
                    whatHappens: row.whatHappens, paths: row.parts.flatMap(\.paths).map(\.path), staleBytes: row.staleBytes,
                    goesToTrash: !row.parts.isEmpty && row.parts.allSatisfy {
                        $0.method == .trash || (removal == .trash && !$0.method.isCommand)
                    },
                    openApps: Set(row.parts.flatMap(\.requiresClosedApps)).filter(context.env.isRunning).sorted())
            }
        }
    }

    var fileFindings: [AgentFinding] {
        largeFiles.files.map { file in
            AgentFinding(
                id: AgentFinding.id(.largeFiles, file.id), section: .largeFiles, title: file.name, kind: file.kindTitle,
                bytes: file.bytes, isSafe: false, holdsData: true, modified: file.modified, why: file.read,
                whatHappens: "It moves to the Trash. Sauber can put it back until the Trash is emptied.", paths: [file.path],
                goesToTrash: true)
        }
    }
}

extension CleanSummary {
    /// What a removal came to, for an agent.
    func json(_ units: ByteUnits) -> JSON {
        let skipped = outcomes.compactMap { outcome in outcome.skipped.map { "\(outcome.title): \($0)" } }
        let failed = outcomes.flatMap { outcome in outcome.failures.map { "\(outcome.title): \($0)" } }
        return .fields([
            "removed_items": .count(removedItems), "bytes": .int(freedBytes), "size": .string(ByteFormat.string(freedBytes, units: units)),
            "left_alone": skipped.isEmpty ? nil : .strings(skipped.prefix(20)),
            "failed": failed.isEmpty ? nil : .strings(failed.prefix(20)),
        ])
    }
}
