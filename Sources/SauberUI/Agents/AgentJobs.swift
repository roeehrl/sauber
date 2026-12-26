import Foundation
import Observation
import SauberCore

/// Work an agent started that takes a while: a scan, a clean, an uninstall.
@Observable
final class AgentJob: Identifiable {
    enum State: String { case running, done, failed, stopped }

    let id: String
    let title: String
    /// The title in the person's language, for the bar in the window and for what is pointed
    /// out there. Agents read `title`, which is English like the rest of what they are told.
    let shown: String
    let command: String
    let client: String
    let started = Date()
    /// Nothing else may scan, remove or change something meanwhile.
    let isExclusive: Bool
    /// Where in the window it can be followed, and its result seen.
    let hint: AgentPlaceHint?
    fileprivate(set) var state: State = .running
    fileprivate(set) var ended: Date?
    fileprivate(set) var result: JSON?
    fileprivate(set) var problem: AgentRefusal?
    @ObservationIgnored fileprivate var task: Task<Void, Never>?
    @ObservationIgnored fileprivate var stop: (@MainActor () -> Void)?
    /// What the work is at right now, for whoever follows it.
    @ObservationIgnored var activity: @MainActor () -> String? = { nil }

    fileprivate init(id: String, title: String, shown: String, command: String, client: String, isExclusive: Bool, hint: AgentPlaceHint?) {
        self.id = id
        self.title = title
        self.shown = shown
        self.command = command
        self.client = client
        self.isExclusive = isExclusive
        self.hint = hint
    }

    var json: JSON {
        .fields([
            "job": .string(id), "state": .string(state.rawValue), "what": .string(title),
            "now": state == .running ? .text(activity()) : nil,
            "seconds": .double((ended ?? Date()).timeIntervalSince(started).rounded()),
            "result": result, "problem": problem?.json,
            "show": hint.map { $0.json(state: state, title: shown) },
            "next": state == .running ? "Call sauber_wait with this job to follow it." : nil,
        ])
    }
}

/// The jobs of this launch, newest last. Old ones are forgotten.
@Observable
final class AgentJobs {
    private(set) var all: [AgentJob] = []
    @ObservationIgnored private var count = 0
    /// Told when a job starts and when it ends.
    @ObservationIgnored var changed: (AgentJob) -> Void = { _ in }
    @ObservationIgnored var activity: @MainActor () -> String? = { nil }

    var running: [AgentJob] { all.filter { $0.state == .running } }

    func find(_ id: String) -> AgentJob? { all.first { $0.id == id } }

    func start(
        _ title: String, shown: String? = nil, command: String, client: String, exclusive: Bool, hint: AgentPlaceHint?, stop: (@MainActor () -> Void)?,
        _ work: @escaping @MainActor () async throws -> JSON
    ) -> AgentJob {
        count += 1
        let job = AgentJob(id: "job-\(count)", title: title, shown: shown ?? title, command: command, client: client, isExclusive: exclusive, hint: hint)
        job.stop = stop
        job.activity = activity
        all.append(job)
        if all.count > 60 { all.removeAll { $0.state != .running && all.count > 40 } }
        job.task = Task { [weak self] in
            // Whatever this writes to the log says who asked for it.
            await ActivityEntry.$agent.withValue(client) {
                do {
                    let result = try await work()
                    job.result = result
                    job.state = Task.isCancelled ? .stopped : .done
                } catch {
                    job.problem = error as? AgentRefusal ?? AgentRefusal(.failed, "\(error)")
                    job.state = Task.isCancelled ? .stopped : .failed
                }
            }
            job.ended = Date()
            self?.changed(job)
        }
        changed(job)
        return job
    }

    /// Ends a job. A clean ends after the item it is on, so nothing is left half removed.
    func stop(_ job: AgentJob) {
        guard job.state == .running else { return }
        job.stop?()
        job.task?.cancel()
    }

    /// Waits until a job has ended, but no longer than this.
    func wait(for job: AgentJob, upTo limit: Duration) async {
        let end = ContinuousClock.now + limit
        while job.state == .running, ContinuousClock.now < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }
}

/// What happened, in order, for agents that follow along. A cursor is the number of the last
/// event somebody has seen.
final class AgentEvents {
    struct Event {
        let number: Int
        let date: Date
        let kind: String
        let fields: [String: JSON]
    }

    private var events: [Event] = []
    private(set) var last = 0
    private static let kept = 500

    func post(_ kind: String, _ fields: [String: JSON] = [:]) {
        last += 1
        events.append(Event(number: last, date: Date(), kind: kind, fields: fields))
        if events.count > Self.kept { events.removeFirst(events.count - Self.kept) }
    }

    /// The events after a cursor, and whether some before them are no longer known.
    func after(_ cursor: Int) -> (events: [Event], missed: Bool) {
        let first = events.first?.number ?? last + 1
        // A cursor from before the app was opened again counts as missed too.
        return (events.filter { $0.number > cursor }, cursor > last || cursor + 1 < first)
    }

    func json(after cursor: Int, limit: Int = 50) -> JSON {
        let (found, missed) = after(cursor)
        let shown = found.prefix(limit)
        return .fields([
            "events": .array(shown.map { event in
                JSON.object(event.fields).adding(["event": .string(event.kind), "at": .string(event.date.formatted(.iso8601))])
            }),
            "cursor": .count(cursor > last ? last : shown.last?.number ?? cursor),
            "missed": missed ? "Some events are no longer known. Read the state again with sauber_overview." : nil,
        ])
    }
}

/// The part of Sauber's state whose changes agents are told about.
struct AgentWatched: Equatable {
    var overview: String
    var sections: [SectionID: String]
    var freeBytes: Int64
    var trashItems: Int?
    var update: String?

    init(_ app: AppModel) {
        overview = Self.word(app.phase)
        sections = [:]
        for model in app.sections {
            let state = switch model.phase {
            case .idle: "not scanned"
            case .scanning: "scanning"
            case .ready: "ready"
            case .failed: "failed"
            }
            sections[model.section] = model.isWorking ? "working" : state
        }
        freeBytes = app.volume.freeBytes
        trashItems = app.stats.trash?.items
        update = app.updates.isNewer ? app.updates.release?.version : nil
    }

    static func word(_ phase: AppModel.Phase) -> String {
        switch phase {
        case .ready: "not scanned"
        case .scanning: "scanning"
        case .results: "scanned"
        case .cleaning: "cleaning"
        case .done: "cleaned"
        }
    }

    /// Posts what differs from before.
    func post(since old: AgentWatched, to events: AgentEvents) {
        if overview != old.overview { events.post("overview", ["state": .string(overview)]) }
        for (section, state) in sections.sorted(by: { $0.key.rawValue < $1.key.rawValue }) where old.sections[section] != state {
            events.post("section", ["section": .string(section.rawValue), "state": .string(state)])
        }
        // A disk changes all the time. Only what a person would notice counts.
        if abs(freeBytes - old.freeBytes) >= 50_000_000 {
            events.post("free_space", ["free_bytes": .int(freeBytes), "before_bytes": .int(old.freeBytes)])
        }
        if trashItems != old.trashItems { events.post("trash", ["items": trashItems.map { .count($0) } ?? .null]) }
        if let update, update != old.update { events.post("update_available", ["version": .string(update)]) }
    }
}
