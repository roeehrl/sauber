import AppKit
import Foundation
import Synchronization

/// `sauber mcp`: carries messages between an agent's client, which started it, and the Sauber
/// app. It decides nothing and does nothing itself, except to introduce Sauber while that is
/// closed.
///
/// The work is done in the app because macOS gives access to the disk to the program that is
/// responsible for a process. A scanner started here would see what the agent's client may
/// see, not what Sauber may see.
///
/// If Sauber is closed, it is opened in the background: no window, and what is in front stays
/// in front. If it closes later, the next request opens it again.
public actor AgentRelay {
    private let endpoint: AgentEndpoint
    private let client: AgentConnection
    /// Opens Sauber in the background. Tests put their own here.
    private let open: @Sendable () async throws -> Void
    private let isTurnedOff: @Sendable () -> Bool
    private let requirement: String?
    private let patience: Duration
    private let report: @Sendable (String) -> Void

    private var app: AgentConnection?
    /// The opening of a client of the older protocol, to repeat to an app that was reopened.
    private var opening: Data?
    /// What the client is waiting for, by the text of its id.
    private var waiting: [String: JSON] = [:]
    /// The person pressed Disconnect: the relay does not come back by itself.
    private var wasSentAway = false

    /// `repeated` marks the answer to an opening that the client did not ask for a second time.
    private static let repeated: JSON = "sauber.relay.reopened"

    public init(
        endpoint: AgentEndpoint, client: AgentConnection, isTurnedOff: @escaping @Sendable () -> Bool,
        requirement: String? = HelperSigning.callerRequirement(), patience: Duration = .seconds(30),
        report: @escaping @Sendable (String) -> Void = { _ in }, open: @escaping @Sendable () async throws -> Void
    ) {
        self.endpoint = endpoint
        self.client = client
        self.isTurnedOff = isTurnedOff
        self.requirement = requirement
        self.patience = patience
        self.report = report
        self.open = open
    }

    /// Carries messages until the client hangs up.
    public func run() async {
        client.start()
        for await line in client.lines { await take(line) }
        app?.close()
    }

    /// One message from the client.
    private func take(_ line: Data) async {
        guard let message = JSON.parse(line) else {
            client.send(Self.error(id: .null, code: -32700, "This is not JSON"))
            return
        }
        let id = message["id"]
        let isRequest = id != nil && message["method"] != nil
        if message["method"]?.string == "initialize" { opening = line }
        if app == nil {
            // Nothing is worth opening an app for that only says something. And a client asks
            // who this is each time it starts: that is answered here.
            if !isRequest { return }
            if !wasSentAway, !isTurnedOff(), let catalogue = endpoint.readCatalogue(),
               let answer = AgentHandshake(catalogue: catalogue).answer(message) {
                client.send(answer)
                return
            }
        }
        let app: AgentConnection
        do {
            app = try await connected(for: message)
        } catch {
            report("\(error)")
            if isRequest, let id { client.send(Self.error(id: id, code: -32000, "\(error)")) }
            return
        }
        if isRequest, let id { waiting[id.text] = id }
        if !app.send(line: line) { lost(app) }
    }

    // MARK: - The app

    private func connected(for message: JSON) async throws -> AgentConnection {
        if let app { return app }
        if wasSentAway {
            throw AgentLinkError("The person disconnected this agent in Sauber. Carry on without it, or ask them to connect it again from this client.")
        }
        if isTurnedOff() {
            throw AgentLinkError("Agents are turned off in Sauber. The person can turn them on in Sauber's Settings, Agents.")
        }
        let fresh = try await reach()
        app = fresh
        Task { await self.listen(to: fresh) }
        if let opening, message["method"]?.string != "initialize", var again = JSON.parse(opening)?.object {
            again["id"] = Self.repeated
            fresh.send(.object(again))
            fresh.send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        }
        return fresh
    }

    /// Connects to the running app, or opens it and waits until it listens.
    private func reach() async throws -> AgentConnection {
        if endpoint.read() != nil, let there = try? await greet() { return there }
        try await open()
        let clock = ContinuousClock()
        let end = clock.now + patience
        var why: any Error = AgentLinkError("Sauber did not start to listen in time")
        while clock.now < end {
            if endpoint.read() != nil {
                do {
                    return try await greet()
                } catch {
                    why = error
                    if (error as? AgentLinkError)?.description.contains("Update") == true { throw error }
                }
            }
            if isTurnedOff() { throw AgentLinkError("Agents are turned off in Sauber's Settings, Agents.") }
            try? await Task.sleep(for: .milliseconds(150))
        }
        throw why
    }

    /// Shows the secret and hears whether the app takes this relay in.
    private func greet() async throws -> AgentConnection {
        guard let note = endpoint.read() else { throw AgentLinkError("Sauber is not running") }
        guard note.wire == AgentEndpoint.wireVersion else {
            throw AgentLinkError("This connection is from another version of Sauber than the app (\(note.version)). Update Sauber, then restart the connection in this client.")
        }
        let connection = try AgentListener.connect(to: endpoint.socket)
        do {
            // Before the secret leaves this process.
            try connection.checkPeer(requirement: requirement)
        } catch {
            connection.close()
            throw error
        }
        connection.start()
        connection.send([
            "sauber": "hello", "wire": .count(AgentEndpoint.wireVersion), "version": .string(AppInfo.version),
            "secret": .string(note.secret),
        ])
        var lines = connection.lines.makeAsyncIterator()
        guard let first = await lines.next(), let answer = JSON.parse(first) else {
            throw AgentLinkError("Sauber hung up")
        }
        guard answer["sauber"]?.string == "welcome" else {
            connection.close()
            throw AgentLinkError(answer["message"]?.string ?? "Sauber did not take this agent in")
        }
        return connection
    }

    private func listen(to app: AgentConnection) async {
        for await line in app.lines {
            guard let message = JSON.parse(line) else { continue }
            if message["sauber"]?.string == "goodbye" {
                wasSentAway = true
                continue
            }
            if let id = message["id"] {
                if id == Self.repeated { continue }
                waiting[id.text] = nil
            }
            client.send(line: line)
        }
        lost(app)
    }

    /// The app closed. Whatever was under way gets an answer, so the client never hangs.
    private func lost(_ gone: AgentConnection) {
        guard app === gone else { return }
        app = nil
        gone.close()
        let why = wasSentAway
            ? "The person disconnected this agent in Sauber."
            : "Sauber was closed before it could answer. The next call opens it again; look at sauber_overview before repeating a change."
        for id in waiting.values { client.send(Self.error(id: id, code: -32000, why)) }
        waiting = [:]
    }

    private static func error(id: JSON, code: Int64, _ message: String) -> JSON {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .int(code), "message": .string(message)]]
    }
}

public extension AgentRelay {
    /// The arguments Sauber is started with for an agent: no window, no Dock icon.
    static let launchArgument = "--agent"

    /// `sauber mcp`. Runs until the client closes standard input.
    static func runCommand(context: AppContext) async -> Int32 {
        let file = context.paths.settings
        let relay = AgentRelay(
            endpoint: AgentEndpoint(paths: context.paths), client: AgentConnection(input: STDIN_FILENO, output: STDOUT_FILENO),
            // Read again each time: the person may have moved the switch meanwhile.
            isTurnedOff: { AgentPolicy.isForbidden || !SettingsStore(file: file).value.agentsEnabled },
            report: { try? FileHandle.standardError.write(contentsOf: Data("sauber mcp: \($0)\n".utf8)) },
            open: { try await openApp() })
        await relay.run()
        return 0
    }

    /// Opens the Sauber.app this command is in, behind everything else.
    @MainActor private static func openApp() async throws {
        guard let app = AppInfo.appBundleURL else {
            throw AgentLinkError("Sauber is not running, and this command is not inside Sauber.app, so it cannot open it")
        }
        let how = NSWorkspace.OpenConfiguration()
        how.activates = false
        how.addsToRecentItems = false
        how.arguments = [launchArgument]
        // macOS starts the app, not this process, so a home folder set for this one, as tests
        // do, has to be handed on. Otherwise the two would never meet.
        if let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] {
            how.environment = ["CFFIXED_USER_HOME": home]
        }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: how)
        } catch {
            throw AgentLinkError("Sauber could not be opened: \(error.localizedDescription)")
        }
    }
}
