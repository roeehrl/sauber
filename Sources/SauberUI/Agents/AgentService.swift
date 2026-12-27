import AppKit
import Foundation
import Observation
import SauberCore

/// What the agents of this app share: the commands they can run, what is running for them,
/// who is connected, and whether the person has stopped them.
@Observable
public final class AgentService {
    @ObservationIgnored unowned let app: AppModel
    let jobs = AgentJobs()
    @ObservationIgnored let plans: AgentPlans
    @ObservationIgnored let events = AgentEvents()
    /// The window, as agents see and steer it.
    public let window: AgentWindow
    /// Tests put a folder with a short path here: a socket takes no more than 103 letters.
    @ObservationIgnored var endpoint: AgentEndpoint

    /// The clients that are connected right now, oldest first.
    private(set) var sessions: [AgentSession] = []
    /// The person pressed Stop: nothing is changed or shown until they press Resume.
    public private(set) var isStopped = false
    /// Why agents cannot connect although the switch is on.
    public private(set) var problem: String?
    public private(set) var isListening = false

    @ObservationIgnored private var listener: AgentListener?
    @ObservationIgnored private var secret = ""
    /// What a relay has to show.
    var currentSecret: String { secret }
    @ObservationIgnored private var acceptTask: Task<Void, Never>?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored let log: AgentCallLog
    /// Whether the other end must be signed by the same team. Tests turn it off.
    @ObservationIgnored var requirement: String? = HelperSigning.callerRequirement()
    /// An agent nobody has heard from for this long is hung up on, when Sauber was only
    /// opened for it. Its next call opens Sauber again.
    @ObservationIgnored var patience: TimeInterval = 900

    init(app: AppModel) {
        self.app = app
        self.plans = AgentPlans(app: app)
        self.endpoint = AgentEndpoint(paths: app.context.paths)
        self.log = AgentCallLog(file: app.context.isDemo ? nil : endpoint.log)
        self.window = AgentWindow(app: app)
        jobs.changed = { [weak self] job in self?.moved(job) }
        jobs.activity = { [weak self] in self?.activity }
    }

    // MARK: - Listening

    /// Opens or closes the door, as the switch in Settings and the Mac's policy say.
    public func matchSettings() {
        let wanted = app.settings.value.agentsEnabled && !AgentPolicy.isForbidden && !app.context.isDemo && app.edition.has(.agents)
        if wanted, listener == nil {
            listen()
        } else if !wanted, listener != nil {
            stopListening()
        }
    }

    /// The switch in Settings. An agent cannot reach it.
    public func setEnabled(_ on: Bool) {
        app.settings.value.agentsEnabled = on
        matchSettings()
    }

    /// Set by a configuration profile, so the switch cannot turn it on.
    public var isForbidden: Bool { AgentPolicy.isForbidden }

    func listen() {
        do {
            try endpoint.prepare()
            secret = try AgentEndpoint.newSecret()
            let listener = try AgentListener(at: endpoint.socket)
            try endpoint.write(Self.catalogue)
            try endpoint.write(AgentEndpoint.Note(secret: secret))
            self.listener = listener
            listener.start()
            window.watchEscape()
            isListening = true
            problem = nil
            acceptTask = Task { [weak self] in
                for await connection in listener.connections {
                    guard let self else { return }
                    Task { await self.serve(connection) }
                }
            }
            watchTask = Task { [weak self] in await self?.watch() }
            idleTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    self?.letGoOfIdle()
                }
            }
        } catch {
            problem = L("Agents cannot connect. \(String(describing: error))")
        }
    }

    func stopListening() {
        for session in sessions { disconnect(session) }
        listener?.close()
        listener = nil
        endpoint.clear()
        window.stopWatchingEscape()
        acceptTask?.cancel()
        watchTask?.cancel()
        idleTask?.cancel()
        isListening = false
    }

    /// Before the app quits: takes the note away, so no relay looks for this process.
    public func close() {
        guard listener != nil else { return }
        listener?.close()
        listener = nil
        endpoint.clear()
    }

    /// Tells agents what changed, wherever the change came from.
    private func watch() async {
        var last: AgentWatched?
        await observing({ [weak self] in self.map { AgentWatched($0.app) } }) { [events] now in
            guard let now else { return false }
            if let last { now.post(since: last, to: events) }
            last = now
            return true
        }
    }

    // MARK: - Who is there

    func add(_ session: AgentSession) { sessions.append(session) }
    func remove(_ session: AgentSession) { sessions.removeAll { $0 === session } }

    /// Ends an agent's connection. It does not come back by itself.
    func disconnect(_ session: AgentSession) {
        session.connection?.postAndClose(["sauber": "goodbye"])
        remove(session)
        if activeSessions.isEmpty { window.clearMarks() }
        events.post("disconnected", ["client": .string(session.name)])
    }

    /// The agents that did something lately. Those the bar names.
    var activeSessions: [AgentSession] { sessions.filter { $0.isActive || jobs.running.map(\.client).contains($0.name) } }

    /// Whether the app is needed for an agent, now that no window needs it.
    public var needsTheApp: Bool { !sessions.isEmpty || !jobs.running.isEmpty }

    /// Set when Sauber was opened by an agent and nobody has opened a window since.
    @ObservationIgnored public var isOnlyForAgents = false
    /// Called when the last agent has gone and nothing runs for one.
    @ObservationIgnored public var lastAgentLeft: () -> Void = {}

    private func letGoOfIdle() {
        guard isOnlyForAgents else { return }
        if jobs.running.isEmpty {
            for session in sessions where Date().timeIntervalSince(session.lastSeen) > patience {
                // Not a goodbye: the relay opens Sauber again when it has something to do.
                session.connection?.close()
                remove(session)
            }
        }
        if !needsTheApp { lastAgentLeft() }
    }

    // MARK: - Stop

    /// Ends what runs for agents and lets them change and show nothing until `resume`.
    public func stop() {
        guard !isStopped else { return }
        isStopped = true
        for job in jobs.running { jobs.stop(job) }
        window.clearMarks()
        events.post("stopped")
    }

    public func resume() {
        guard isStopped else { return }
        isStopped = false
        events.post("resumed")
    }

    func requireNotStopped() throws(AgentRefusal) {
        guard isStopped else { return }
        throw .init(.stopped, "The person pressed Stop in Sauber. You can still read. Nothing is started, changed or shown until they press Resume there. Say so and carry on without it; do not try again by yourself.")
    }

    // MARK: - What is going on

    /// What keeps the disk or a section busy, whoever asked for it.
    var whatIsRunning: String? {
        switch app.phase {
        case .scanning: return "a scan of the whole Mac"
        case .cleaning: return "a clean"
        default: break
        }
        // The deep scan only reads and may take an hour. It does not stand in the way.
        for model in app.sections {
            if model.phase.isScanning { return "a scan of \(model.section.title)" }
            if model.isWorking, model.section != .protection || app.protection.isClearing { return "work in \(model.section.title)" }
        }
        if app.stats.isEmptyingTrash { return "emptying the Trash" }
        if app.access.helperIsBusy { return "installing or removing the helper tool" }
        return nil
    }

    /// What a scan or a clean is at right now.
    var activity: String? { activity(forPerson: false) }

    /// - forPerson: in the person's language, for the bar in the window. Agents are told in English.
    func activity(forPerson: Bool) -> String? {
        if let progress = app.systemJunk.cleanProgress ?? app.developer.cleanProgress {
            return forPerson ? L("Clearing \(progress.title)") : "Clearing \(progress.title)"
        }
        if app.phase == .scanning {
            let what = app.currentActivity, share = "\(Int(app.scanProgress * 100))%"
            if what.isEmpty { return share }
            return forPerson ? L("\(share), looking at \(what)") : "\(share), looking at \(what)"
        }
        for model in app.sections {
            if case .scanning(let what) = model.phase, !what.isEmpty { return forPerson ? L("Looking at \(what)") : "Looking at \(what)" }
        }
        return nil
    }

    private func moved(_ job: AgentJob) {
        events.post("job", ["job": .string(job.id), "what": .string(job.title), "state": .string(job.state.rawValue)])
        DockProgress.show(jobs.running.first { $0.isExclusive }?.title, activity: { [weak self] in self?.app.scanProgress })
    }

    // MARK: - Running a command

    /// Runs one command for a client: the one way in, for the catalogue tool and for every
    /// other tool. Checks everything first and writes the call down.
    func run(_ name: String, _ args: [String: JSON], for session: AgentSession) async throws(AgentRefusal) -> JSON {
        guard let command = AgentCommands.find(name) else {
            throw .notFound("There is no command \"\(name)\". sauber_commands lists them.")
        }
        let started = ContinuousClock.now
        session.did(command.name)
        do throws(AgentRefusal) {
            let answer = try await perform(command, args, client: session.name)
            log.note(client: session.name, command: name, outcome: "ok", took: ContinuousClock.now - started)
            return answer
        } catch {
            log.note(client: session.name, command: name, outcome: error.code.rawValue, took: ContinuousClock.now - started)
            throw error
        }
    }

    private func perform(_ command: AgentCommand, _ args: [String: JSON], client: String) async throws(AgentRefusal) -> JSON {
        if command.effect != .read { try requireNotStopped() }
        try AgentParam.check(args, against: command.effect == .danger ? command.params + [.confirm] : command.params)
        if command.effect == .danger, args["confirm"]?.bool != true {
            throw .init(.needsConfirm, "\(command.name) needs \"confirm\": true. \(command.summary) Ask the person first unless they asked for exactly this. Nothing was done.")
        }
        let call = AgentCall(service: self, command: command, client: client, args: args)
        let result: Result<JSON, AgentRefusal> = await ActivityEntry.$agent.withValue(client) {
            do {
                return .success(try await command.run(call))
            } catch {
                return .failure(error as? AgentRefusal ?? AgentRefusal(.failed, "\(error)"))
            }
        }
        var answer = try result.get()
        if answer["show"] == nil, let hint = command.shows(call) { answer = answer.adding(["show": hint.json()]) }
        return answer
    }
}

/// One client that is connected.
@Observable
final class AgentSession: Identifiable {
    let id = UUID()
    /// As it introduced itself: "Claude Code".
    var name = L("An agent")
    let since = Date()
    private(set) var lastSeen = Date()
    /// The last command it ran.
    private(set) var lastCommand: String?
    /// It did something in the last few minutes.
    private(set) var isActive = false
    @ObservationIgnored let connection: AgentConnection?
    @ObservationIgnored var requests: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var calls = AgentRate(limit: 240, seconds: 60)
    @ObservationIgnored var intents = AgentRate(limit: 30, seconds: 60)
    @ObservationIgnored var navigations = AgentRate(limit: 1, seconds: 1)
    @ObservationIgnored private var fading: Task<Void, Never>?

    init(connection: AgentConnection? = nil, name: String? = nil) {
        self.connection = connection
        if let name { self.name = name }
    }

    func heard() { lastSeen = Date() }

    /// - command: nil when it only looked at the window or showed something there.
    func did(_ command: String?) {
        heard()
        if let command { lastCommand = command }
        isActive = true
        fading?.cancel()
        fading = Task { [weak self] in
            try? await Task.sleep(for: .seconds(180))
            if !Task.isCancelled { self?.isActive = false }
        }
    }

    /// The names clients give themselves are meant for programs.
    static func title(_ name: String) -> String {
        switch name.lowercased() {
        case "claude-code": "Claude Code"
        case "claude-ai", "claude-desktop": "Claude"
        case "codex-mcp-client", "codex": "Codex"
        case "cursor-vscode", "cursor": "Cursor"
        default:
            String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init).prefix(40))
        }
    }
}

/// So many calls in so many seconds.
struct AgentRate {
    let limit: Int
    let seconds: TimeInterval
    private var times: [Date] = []

    init(limit: Int, seconds: TimeInterval) {
        self.limit = limit
        self.seconds = seconds
    }

    /// Whether one more fits, and if so counts it.
    mutating func take(now: Date = Date()) -> Bool {
        times.removeAll { now.timeIntervalSince($0) >= seconds }
        guard times.count < limit else { return false }
        times.append(now)
        return true
    }
}

/// The record of what agents asked for: who, which command, what came of it, how long it
/// took. Not what was in it.
final class AgentCallLog {
    struct Line: Codable, Equatable {
        var date: Date
        var client: String
        var command: String
        var outcome: String
        var milliseconds: Int
    }

    private let file: URL?
    private(set) var recent: [Line] = []
    private static let longest = 2 << 20

    init(file: URL?) {
        self.file = file
    }

    func note(client: String, command: String, outcome: String, took: Duration) {
        let (seconds, attoseconds) = took.components
        let line = Line(
            date: Date(), client: client, command: command, outcome: outcome,
            milliseconds: Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000))
        recent.append(line)
        if recent.count > 100 { recent.removeFirst() }
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var data = try? encoder.encode(line) else { return }
        data.append(0x0A)
        // One file back is kept, so the record never grows without end.
        if let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size > Self.longest {
            let old = file.appendingPathExtension("old")
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.moveItem(at: file, to: old)
        }
        let descriptor = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { return }
        try? FileHandle(fileDescriptor: descriptor, closeOnDealloc: true).write(contentsOf: data)
    }
}

/// A percentage on the Dock icon while something runs for an agent, since nothing is brought
/// to the front to show it.
enum DockProgress {
    private static var ticker: Task<Void, Never>?

    static func show(_ title: String?, activity: @escaping @MainActor () -> Double?) {
        ticker?.cancel()
        ticker = nil
        // Only an app with a Dock icon has something to write on. Tests have no app at all.
        guard let app = NSApp, app.activationPolicy() == .regular else { return }
        guard title != nil else {
            app.dockTile.badgeLabel = nil
            return
        }
        ticker = Task {
            while !Task.isCancelled {
                let done = activity() ?? 0
                app.dockTile.badgeLabel = done > 0 && done < 1 ? "\(Int(done * 100))%" : "…"
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
