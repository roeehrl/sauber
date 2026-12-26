import Darwin
import Foundation
import Synchronization
import Testing
@testable import SauberCore

/// A folder with a path short enough for a socket.
struct ShortFolder {
    let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("sb-\(UInt32.random(in: .min ... .max))")
    func remove() { try? FileManager.default.removeItem(at: url) }
}

/// The client's end of a relay: writes requests and reads what comes back.
private final class Client: Sendable {
    let relayEnd: AgentConnection
    private let mine: AgentConnection
    /// Where requests go. Closing it is what the relay sees when a client ends.
    private let requests: FileHandle
    private let answers = Mutex<[JSON]>([])

    init() {
        var up: [Int32] = [0, 0], down: [Int32] = [0, 0]
        pipe(&up)
        pipe(&down)
        relayEnd = AgentConnection(input: up[0], output: down[1])
        mine = AgentConnection(input: down[0], output: down[0])
        requests = FileHandle(fileDescriptor: up[1], closeOnDealloc: false)
        mine.start()
        Task { [mine, weak self] in
            for await line in mine.lines { if let answer = JSON.parse(line) { self?.answers.withLock { $0.append(answer) } } }
        }
    }

    func send(_ message: JSON) { requests.write(message.data + Data("\n".utf8)) }
    func send(line: String) { requests.write(Data((line + "\n").utf8)) }
    func hangUp() { try? requests.close() }

    func answer(to id: JSON) async -> JSON? {
        let limit = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < limit {
            if let found = answers.withLock({ $0.first { $0["id"] == id } }) { return found }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }

    func count(of id: JSON) -> Int { answers.withLock { $0.filter { $0["id"] == id }.count } }
}

/// Stands in for the app: lets relays in and answers "echo"; "hold" is never answered.
private final class FakeApp: Sendable {
    let endpoint: AgentEndpoint
    let secret: String
    private let state = Mutex<(listener: AgentListener?, relays: [AgentConnection], heard: [JSON], opened: Int)>((nil, [], [], 0))

    init(_ folder: ShortFolder, secret: String = "s3cret") {
        endpoint = AgentEndpoint(folder: folder.url)
        self.secret = secret
    }

    var heard: [JSON] { state.withLock { $0.heard } }
    var opened: Int { state.withLock { $0.opened } }

    func open(noted: String? = nil) throws {
        try endpoint.prepare()
        let listener = try AgentListener(at: endpoint.socket)
        try endpoint.write(AgentEndpoint.Note(secret: noted ?? secret))
        state.withLock {
            $0.listener = listener
            $0.opened += 1
        }
        listener.start()
        Task { for await relay in listener.connections { Task { await self.serve(relay) } } }
    }

    private func serve(_ relay: AgentConnection) async {
        relay.start()
        var lines = relay.lines.makeAsyncIterator()
        guard let hello = await lines.next().flatMap(JSON.parse), AgentEndpoint.same(hello["secret"]?.string ?? "", secret) else {
            relay.postAndClose(["message": "wrong secret"])
            return
        }
        relay.send(["sauber": "welcome"])
        state.withLock { $0.relays.append(relay) }
        while let line = await lines.next() {
            guard let message = JSON.parse(line) else { continue }
            state.withLock { $0.heard.append(message) }
            guard let id = message["id"], message["method"] != "hold" else { continue }
            relay.send(["jsonrpc": "2.0", "id": id, "result": ["echo": message["method"] ?? .null]])
        }
    }

    func close(saying last: JSON? = nil) {
        let (listener, relays) = state.withLock { state in
            defer {
                state.listener = nil
                state.relays = []
            }
            return (state.listener, state.relays)
        }
        endpoint.clear()
        listener?.close()
        for relay in relays {
            if let last { relay.postAndClose(last) } else { relay.close() }
        }
    }
}

struct AgentLinkTests {
    private func relay(
        _ client: Client, _ app: FakeApp, isTurnedOff: @escaping @Sendable () -> Bool = { false }, patience: Duration = .seconds(30),
        open: (@Sendable () async throws -> Void)? = nil
    ) -> Task<Void, Never> {
        let relay = AgentRelay(
            endpoint: app.endpoint, client: client.relayEnd, isTurnedOff: isTurnedOff, requirement: nil, patience: patience,
            open: open ?? { try app.open() })
        return Task { await relay.run() }
    }

    private func call(_ id: JSON, _ method: JSON = "echo") -> JSON { ["jsonrpc": "2.0", "id": id, "method": method] }

    @Test func aRequestOpensTheAppAndOneThatRunsIsUsed() async throws {
        let folder = ShortFolder(), client = Client()
        defer { folder.remove() }
        let app = FakeApp(folder)
        let running = relay(client, app)
        client.send(call(1))
        #expect(await client.answer(to: 1)?["result"]?["echo"] == "echo")
        client.send(call("two"))
        #expect(await client.answer(to: "two") != nil)
        #expect(app.opened == 1)
        client.hangUp()
        await running.value
        app.close()
    }

    /// Clients ask who Sauber is each time they start. That opens nothing.
    @Test func gettingAcquaintedOpensNothing() async throws {
        let folder = ShortFolder(), client = Client()
        defer { folder.remove() }
        let app = FakeApp(folder)
        try app.endpoint.prepare()
        try app.endpoint.write(AgentCatalogue(instructions: "How to", tools: [["name": "one"]]))
        let running = relay(client, app)
        client.send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]])
        client.send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        client.send(call(2, "tools/list"))
        #expect(await client.answer(to: 1)?["result"]?["instructions"] == "How to")
        #expect(await client.answer(to: 2)?["result"]?["tools"]?.array?.count == 1)
        #expect(app.opened == 0)
        // The app that opens later hears the opening once more, and the client nothing of it.
        client.send(call(3))
        #expect(await client.answer(to: 3) != nil)
        #expect(app.heard.map { $0["method"] } == ["initialize", "notifications/initialized", "echo"])
        #expect(client.count(of: "sauber.relay.reopened") == 0)
        client.hangUp()
        await running.value
        app.close()
    }

    @Test func anAppThatClosesLeavesNoRequestWithoutAnAnswer() async throws {
        let folder = ShortFolder(), client = Client()
        defer { folder.remove() }
        let app = FakeApp(folder)
        let running = relay(client, app)
        client.send(call(1, "hold"))
        let limit = ContinuousClock.now + .seconds(60)
        while app.heard.isEmpty, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
        app.close()
        #expect(await client.answer(to: 1)?["error"]?["message"]?.string?.contains("was closed") == true)
        client.send(call(2))
        #expect(await client.answer(to: 2)?["result"] != nil)
        #expect(app.opened == 2, "the next call opens it again")
        client.hangUp()
        await running.value
        app.close()
    }

    @Test func whoWasSentAwayStaysAway() async throws {
        let folder = ShortFolder(), client = Client()
        defer { folder.remove() }
        let app = FakeApp(folder)
        let running = relay(client, app)
        client.send(call(1))
        _ = await client.answer(to: 1)
        client.send(call(2, "hold"))
        let limit = ContinuousClock.now + .seconds(60)
        while app.heard.count < 2, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
        app.close(saying: ["sauber": "goodbye"])
        #expect(await client.answer(to: 2)?["error"]?["message"]?.string?.contains("disconnected") == true)
        client.send(call(3))
        #expect(await client.answer(to: 3)?["error"]?["message"]?.string?.contains("disconnected") == true)
        #expect(app.opened == 1)
        client.hangUp()
        await running.value
    }

    @Test func nothingIsOpenedWhileAgentsAreTurnedOff() async throws {
        let folder = ShortFolder(), client = Client()
        defer { folder.remove() }
        let app = FakeApp(folder)
        let running = relay(client, app, isTurnedOff: { true })
        client.send(call(1))
        #expect(await client.answer(to: 1)?["error"]?["message"]?.string?.contains("turned off") == true)
        client.send(line: "this is no JSON")
        #expect(await client.answer(to: .null)?["error"]?["code"]?.int == -32700)
        #expect(app.opened == 0)
        client.hangUp()
        await running.value
    }

    @Test func aWrongSecretIsNotLetIn() async throws {
        let folder = ShortFolder(), client = Client()
        defer { folder.remove() }
        let app = FakeApp(folder)
        try app.open(noted: "guess!")
        let running = relay(client, app, patience: .milliseconds(300)) {}
        client.send(call(1))
        #expect(await client.answer(to: 1)?["error"]?["message"] == "wrong secret")
        #expect(app.heard.isEmpty)
        client.hangUp()
        await running.value
        app.close()
    }

    @Test func theFolderIsClosedToOthersAndANoteOfADeadAppDoesNotCount() throws {
        let folder = ShortFolder()
        defer { folder.remove() }
        let endpoint = AgentEndpoint(folder: folder.url)
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o777])
        try endpoint.prepare()
        try endpoint.write(AgentEndpoint.Note(secret: "x"))
        let listener = try AgentListener(at: endpoint.socket)
        listener.start()
        func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        #expect(try mode(folder.url) == 0o700)
        #expect(try mode(endpoint.noteFile) == 0o600)
        #expect(try mode(endpoint.socket) == 0o600)
        #expect(endpoint.read()?.secret == "x")
        endpoint.clear(pid: 1)
        #expect(endpoint.read() != nil, "only its own note is taken away")
        listener.close()
        endpoint.clear()
        #expect(endpoint.read() == nil)

        let gone = Process()
        gone.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try gone.run()
        gone.waitUntilExit()
        try endpoint.write(AgentEndpoint.Note(pid: gone.processIdentifier, secret: "x"))
        #expect(endpoint.read() == nil)
    }

    @Test func secrets() throws {
        let one = try AgentEndpoint.newSecret()
        #expect(one.count == 64)
        #expect(try AgentEndpoint.newSecret() != one)
        #expect(AgentEndpoint.same(one, one))
        #expect(!AgentEndpoint.same(one, String(one.dropLast()) + "x"))
        #expect(!AgentEndpoint.same("", ""), "no secret opens nothing")
    }

    @Test func aPathTooLongForASocketIsSaid() {
        let long = URL(fileURLWithPath: "/tmp/" + String(repeating: "a", count: 120))
        #expect(throws: AgentLinkError.self) { try AgentListener(at: long) }
    }

    /// What signed parts of Sauber ask of each other, asked of a program that is not one.
    @Test func aProgramThatIsNotSignedByTheTeamIsRefused() async throws {
        let folder = ShortFolder()
        defer { folder.remove() }
        let app = FakeApp(folder)
        try app.open()
        let connection = try AgentListener.connect(to: app.endpoint.socket)
        try connection.checkPeer(requirement: nil)
        #expect(throws: AgentLinkError.self) {
            try connection.checkPeer(requirement: "anchor apple generic and certificate leaf[subject.OU] = \"NOTATEAM00\"")
        }
        connection.close()
        app.close()
    }
}

struct AgentHandshakeTests {
    let handshake = AgentHandshake(catalogue: AgentCatalogue(instructions: "How to", tools: [["name": "one"]]))
    static func meta(_ version: String = AgentHandshake.version) -> JSON {
        ["_meta": [
            "io.modelcontextprotocol/protocolVersion": .string(version), "io.modelcontextprotocol/clientCapabilities": [:],
            "io.modelcontextprotocol/clientInfo": ["name": "a", "title": "A Client"],
        ]]
    }

    @Test func theNewerProtocol() throws {
        let discovery = try #require(handshake.answer(["jsonrpc": "2.0", "id": 1, "method": "server/discover", "params": Self.meta()]))
        #expect(discovery["result"]?["supportedVersions"] == [.string(AgentHandshake.version)])
        #expect(discovery["result"]?["resultType"] == "complete")
        let list = try #require(handshake.answer(["jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": Self.meta()]))
        #expect(list["result"]?["tools"]?.array?.count == 1)
        #expect(list["result"]?["ttlMs"] != nil)
        let ping = handshake.answer(["jsonrpc": "2.0", "id": 3, "method": "ping", "params": Self.meta()])
        #expect(ping?["error"]?["code"]?.int == -32601)
        #expect(AgentHandshake.clientName(["method": "tools/list", "params": Self.meta()]) == "A Client")
    }

    @Test func aVersionNobodyKnowsAndAMissingOne() {
        let wrong = handshake.answer(["jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": Self.meta("2030-01-01")])
        #expect(wrong?["error"]?["code"]?.int == -32022)
        #expect(wrong?["error"]?["data"]?["supported"] == [.string(AgentHandshake.version)])
        #expect(handshake.answer(["jsonrpc": "2.0", "id": 1, "method": "server/discover"])?["error"]?["code"]?.int == -32602)
    }

    @Test func theOlderProtocol() {
        func open(_ version: String) -> JSON? {
            handshake.answer(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": .string(version), "clientInfo": ["name": "old"]]])
        }
        for version in AgentHandshake.olderVersions { #expect(open(version)?["result"]?["protocolVersion"]?.string == version) }
        #expect(open("1999-01-01")?["result"]?["protocolVersion"]?.string == AgentHandshake.olderVersions[0])
        #expect(open("2025-06-18")?["result"]?["resultType"] == nil)
        #expect(handshake.answer(["jsonrpc": "2.0", "id": 1, "method": "ping"])?["result"] == [:])
        #expect(handshake.answer(["jsonrpc": "2.0", "method": "notifications/initialized"]) == nil)
        #expect(handshake.answer(["jsonrpc": "2.0", "id": 1, "method": "tools/call"]) == nil)
    }
}

struct AgentClientsTests {
    private let folder = ShortFolder()
    private let command = URL(fileURLWithPath: "/Applications/Sauber.app/Contents/Resources/bin/sauber")
    private var home: URL { folder.url }

    private func write(_ text: String, to path: String) throws -> URL {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func clients(_ tools: [String] = [], ran: @escaping @Sendable ([String]) -> ProcessOutput = { _ in .init(status: 0, stdout: Data(), stderr: Data()) }) throws -> AgentClients {
        for tool in tools {
            let url = try write("#!/bin/sh\n", to: "tools/\(tool)")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let env = SystemEnvironment(home: home, toolDirectories: [home.appendingPathComponent("tools")])
        return AgentClients(env: env, command: command) { _, arguments in ran(arguments) }
    }

    @Test func aListInJSONKeepsEverythingElse() async throws {
        defer { folder.remove() }
        let file = try write(#"{"theme":"dark","mcpServers":{"other":{"command":"x","env":{"KEY":"k"}}}}"#, to: ".cursor/mcp.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let clients = try clients()
        #expect(clients.state(of: .cursor) == .notConnected)
        #expect(clients.state(of: .claudeDesktop) == .missing)
        try await clients.connect(.cursor)
        #expect(clients.state(of: .cursor) == .connected)
        let list = try #require(JSON.parse(Data(contentsOf: file)))
        #expect(list["theme"] == "dark")
        #expect(list["mcpServers"]?["other"]?["env"]?["KEY"] == "k")
        #expect(list["mcpServers"]?["sauber"] == ["command": .string(command.path), "args": ["mcp"]])
        for name in ["mcp.json", "mcp.json.before-sauber"] {
            let mode = try FileManager.default.attributesOfItem(atPath: home.appendingPathComponent(".cursor/\(name)").path)[.posixPermissions]
            #expect(mode as? Int == 0o600, "\(name) can hold keys of other servers")
        }
        try await clients.disconnect(.cursor)
        #expect(clients.state(of: .cursor) == .notConnected)
        #expect(try JSON.parse(Data(contentsOf: file))?["mcpServers"]?["other"] != nil)
    }

    @Test func aListThatCannotBeReadIsLeftAlone() async throws {
        defer { folder.remove() }
        let text = "{ // a comment\n \"mcpServers\": {} }"
        let file = try write(text, to: ".cursor/mcp.json")
        await #expect(throws: AgentLinkError.self) { try await clients().connect(.cursor) }
        #expect(try String(contentsOf: file, encoding: .utf8) == text)
    }

    @Test func clientsWithACommandKeepTheirListThemselves() async throws {
        defer { folder.remove() }
        let calls = Mutex<[[String]]>([])
        let clients = try clients(["claude", "codex"]) { arguments in
            calls.withLock { $0.append(arguments) }
            return .init(status: 0, stdout: Data(), stderr: Data())
        }
        try await clients.connect(.claudeCode)
        #expect(calls.withLock { $0 } == [["mcp", "add", "--scope", "user", "sauber", "--", command.path, "mcp"]])
        _ = try write("[mcp_servers.other]\ncommand = \"x\"\n\n[mcp_servers.sauber]\ncommand = \"/old/sauber\"\n", to: ".codex/config.toml")
        #expect(clients.state(of: .codex) == .elsewhere("/old/sauber"))
        try await clients.connect(.codex)
        #expect(calls.withLock { $0.dropFirst() } == [["mcp", "remove", "sauber"], ["mcp", "add", "sauber", "--", command.path, "mcp"]])
    }

    @Test func whatTheirCommandSaysIsPassedOn() async throws {
        defer { folder.remove() }
        let clients = try clients(["codex"]) { _ in .init(status: 1, stdout: Data(), stderr: Data("no room\n".utf8)) }
        await #expect(throws: AgentLinkError("codex said: no room")) { try await clients.connect(.codex) }
    }

    @Test func theLinesForOthersAreJSON() throws {
        defer { folder.remove() }
        #expect(try JSON.parse(Data(clients().snippet.utf8))?["mcpServers"]?["sauber"]?["command"]?.string == command.path)
    }
}
