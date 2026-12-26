import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

/// An agent at work on a stand-in Mac.
@MainActor final class AgentAtWork {
    let home: AppHome
    let app: AppModel
    let session = AgentSession(name: "Claude Code")
    var agents: AgentService { app.agents }

    init(helper: any PrivilegedHelper = UnavailableHelper()) throws {
        home = try AppHome()
        app = makeApp(home.context(helper: helper))
        app.agents.add(session)
        app.agents.window.presence = { _ in .none }
        app.agents.window.hold = { _ in nil }
    }

    func windowIsOpen() { agents.window.presence = { _ in .shown } }

    /// Calls a tool as a client does and gives what is in the result.
    @discardableResult
    func tool(_ name: String, _ args: [String: JSON] = [:]) async -> JSON {
        guard let tool = AgentTool.find(name) else { return ["refused": "no tool"] }
        return await agents.call(tool, args, for: session)["structuredContent"] ?? .null
    }

    /// Runs a command and waits for its job.
    @discardableResult
    func run(_ command: String, _ args: [String: JSON] = [:], confirm: Bool? = nil) async -> JSON {
        var call: [String: JSON] = ["command": .string(command), "args": .object(args)]
        if let confirm { call["confirm"] = .bool(confirm) }
        var answer = await tool("sauber_run", call)
        while answer["state"]?.string == "running", let job = answer["job"] {
            answer = await tool("sauber_wait", ["job": job, "seconds": 5])
        }
        return answer
    }

    func scan(_ section: SectionID) async { await run("scan.start", ["section": .string(section.rawValue)]) }
    func ids(_ section: SectionID) async -> [String] {
        await run("findings.list", ["section": .string(section.rawValue)])["rows"]?.array?.compactMap { $0["id"]?.string } ?? []
    }

    deinit { home.remove() }
}

@MainActor @Suite(.serialized) struct AgentCommandTests {
    @Test func aCleanRemovesWhatThePreviewSaidAndNothingElse() async throws {
        let agent = try AgentAtWork()
        await agent.scan(.systemJunk)
        await agent.scan(.developer)
        let junk = try #require(await agent.ids(.systemJunk).first)

        let plan = await agent.run("clean.preview", ["findings": [.string(junk)]])
        let size = try #require(plan["bytes"]?.int)
        #expect((12_000_000..<12_100_000).contains(size))
        #expect(agent.home.exists(AppHome.junk), "a preview removes nothing")

        let refused = await agent.run("clean.run", ["plan": plan["plan"]!])
        #expect(refused["refused"]?.string == "needs_confirm")
        #expect(agent.home.exists(AppHome.junk))

        let done = await agent.run("clean.run", ["plan": plan["plan"]!], confirm: true)
        #expect(done["state"]?.string == "done", "\(done.text)")
        #expect(done["result"]?["bytes"]?.int == size)
        #expect(!agent.home.exists(AppHome.junk))
        #expect(agent.home.exists(AppHome.cache))
        #expect(agent.home.exists(AppHome.sessions))

        let again = await agent.run("clean.run", ["plan": plan["plan"]!], confirm: true)
        #expect(again["refused"]?.string == "stale_plan")
        let entry = try #require(await agent.app.context.log.entries().first)
        #expect(entry.by == "Claude Code")
    }

    @Test func dataThatNothingMakesAgainIsNamedAndNeverPartOfWhatIsSafe() async throws {
        let agent = try AgentAtWork()
        await agent.scan(.developer)
        let rows = await agent.run("findings.list", ["section": "developer"])["rows"]?.array ?? []
        let data = try #require(rows.first { $0["holds_data"]?.bool == true }?["id"]?.string)
        #expect(rows.first { $0["id"]?.string == data }?["safe"]?.bool == false)

        let safe = await agent.run("clean.preview", ["everything_safe": true])
        #expect(safe["rows"]?.array?.contains { $0["id"]?.string == data } == false)
        #expect(safe["warning"] == nil)

        let named = await agent.run("clean.preview", ["findings": [.string(data + "#all")]])
        #expect(named["warning"]?.string?.contains("hold data") == true, "\(named.text)")
    }

    @Test func aPlanIsWorthNothingOnceThingsLookDifferent() async throws {
        let agent = try AgentAtWork()
        await agent.scan(.systemJunk)
        let junk = try #require(await agent.ids(.systemJunk).first)
        let plan = await agent.run("clean.preview", ["findings": [.string(junk)]])
        try agent.home.file("Library/Caches/com.example.app/more.bin", bytes: 9_000_000)
        await agent.scan(.systemJunk)
        let done = await agent.run("clean.run", ["plan": plan["plan"]!], confirm: true)
        #expect(done["refused"]?.string == "stale_plan", "\(done.text)")
        #expect(agent.home.exists(AppHome.junk))
    }

    @Test func whatIsExcludedIsNotListed() async throws {
        let agent = try AgentAtWork()
        let folder = "~/Library/Caches/com.example.app"
        let missing = await agent.run("exclusions.add", ["paths": ["~/Library/Caches/com.example.gone"]])
        #expect(missing["refused"]?.string == "failed", "an agent must not take it for protected")
        let half = await agent.run("exclusions.add", ["paths": ["~/Library/Caches/com.example.gone", .string(folder)]])
        #expect(half["not_excluded"] == ["~/Library/Caches/com.example.gone"], "\(half.text)")
        let added = await agent.run("exclusions.add", ["paths": [.string(folder)]])
        #expect(added["exclusions"]?.array?.count == 1, "\(added.text)")
        await agent.scan(.systemJunk)
        let left = await agent.ids(.systemJunk)
        #expect(!left.contains { $0.contains("com.example.app") }, "\(left)")
        #expect(await agent.run("exclusions.remove", ["paths": [.string(folder)]])["refused"]?.string == "needs_confirm")
        #expect(await agent.run("exclusions.remove", ["paths": [.string(folder)]], confirm: true)["refused"] == nil)
        #expect(agent.app.settings.value.exclusions.isEmpty)
    }

    @Test func whatWentToTheTrashComesBack() async throws {
        let agent = try AgentAtWork()
        let journal = agent.app.context.journal
        // A stand-in for the Trash: nothing here goes near the real one.
        for name in ["film.mov", "taken.zip"] {
            let trashed = try agent.home.file("bin/\(name)", bytes: 5_000)
            await journal.record(original: agent.home.home.appendingPathComponent("Movies/\(name)"), trashed: trashed, bytes: 5_000)
        }
        try agent.home.file("Movies/taken.zip", bytes: 10)
        let rows = await agent.run("trash.restorable")["rows"]?.array ?? []
        #expect(rows.count == 2)
        let done = await agent.run("trash.put_back", ["items": .array(rows.compactMap { $0["id"] })])
        #expect(done["put_back"]?.array?.count == 1, "\(done.text)")
        #expect(done["failed"]?.array?.first?.string?.contains("Something else is at") == true)
        #expect(agent.home.exists("Movies/film.mov"))
        #expect(!agent.home.exists("bin/film.mov"))
        #expect(agent.home.exists("bin/taken.zip"), "what is in the way stays, and so does what waits")
        #expect(agent.app.putBack.items.count == 1)
    }

    @Test func badCallsAreRefusedWithTheWayOut() async throws {
        let agent = try AgentAtWork()
        #expect(await agent.run("nothing.here")["refused"]?.string == "not_found")
        let stranger = await agent.run("findings.explain", ["id": "x"])
        #expect(stranger["message"]?.string == "There is no parameter \"id\". It takes: finding.")
        #expect(await agent.run("scan.start", ["section": "attic"])["refused"]?.string == "bad_request")
        #expect(await agent.run("apps.list")["message"]?.string?.contains("scan.start") == true)
        #expect(await agent.run("clean.preview", ["findings": ["systemJunk:gone"]])["refused"]?.string == "not_found")
        #expect(await agent.run("disk.map", ["path": "/etc"])["refused"]?.string == "unavailable")
        #expect(await agent.run("clean.run", ["plan": "plan-1"], confirm: true)["refused"]?.string == "stale_plan")
    }

    @Test func everyDangerousCommandWantsAYes() async throws {
        let agent = try AgentAtWork()
        for command in AgentCommands.all where command.effect == .danger {
            var args: [String: JSON] = [:]
            for param in command.params where param.isRequired {
                args[param.name] = switch param.kind {
                case .text: "x"
                case .integer: 1
                case .flag: true
                case .texts: ["x"]
                case .choice(let words): .string(words[0])
                case .object: [:]
                case .objects: []
                }
            }
            #expect(await agent.run(command.name, args)["refused"]?.string == "needs_confirm", "\(command.name)")
            #expect(await agent.run(command.name, args, confirm: false)["refused"]?.string == "needs_confirm", "\(command.name)")
        }
    }

    @Test func settingsChangeTogetherOrNotAtAll() async throws {
        let agent = try AgentAtWork()
        let bad = await agent.run("settings.set", ["changes": ["appearance": "dark", "largeFileMinimumBytes": "lots"]], confirm: true)
        #expect(bad["refused"]?.string == "bad_request", "\(bad.text)")
        #expect(agent.app.settings.value.appearance == .system)
        let good = await agent.run("settings.set", ["changes": ["appearance": "dark"]], confirm: true)
        #expect(good["refused"] == nil, "\(good.text)")
        #expect(agent.app.settings.value.appearance == .dark)
    }

    /// The switch for agents is out of their reach.
    @Test func anAgentCannotSeeItsOwnSwitch() async throws {
        let agent = try AgentAtWork()
        let settings = await agent.run("settings.get")
        #expect(settings["settings"]?["agentsEnabled"] == nil)
        #expect(await agent.run("settings.set", ["changes": ["agentsEnabled": true]], confirm: true)["refused"] != nil)
    }

    @Test func stopHoldsEverythingButReading() async throws {
        let agent = try AgentAtWork()
        agent.windowIsOpen()
        await agent.scan(.systemJunk)
        let junk = try #require(await agent.ids(.systemJunk).first)
        let plan = await agent.run("clean.preview", ["findings": [.string(junk)]])
        agent.agents.stop()
        #expect(await agent.run("clean.run", ["plan": plan["plan"]!], confirm: true)["refused"]?.string == "stopped")
        #expect(await agent.run("scan.start")["refused"]?.string == "stopped")
        #expect(await agent.tool("sauber_gui_show", ["screen": "developer"])["answer"]?.string == "stopped")
        #expect(await agent.ids(.systemJunk) == [junk])
        #expect(agent.home.exists(AppHome.junk))
        agent.agents.resume()
        #expect(await agent.run("clean.run", ["plan": plan["plan"]!], confirm: true)["state"]?.string == "done")
    }

    @Test func oneThingRunsAtATime() async throws {
        let agent = try AgentAtWork()
        let gate = AsyncStream<Void>.makeStream()
        let job = agent.agents.jobs.start("Something long", command: "scan.start", client: "Codex", exclusive: true, hint: nil, stop: nil) {
            for await _ in gate.stream { break }
            return [:]
        }
        let busy = await agent.run("scan.start", ["section": "systemJunk"])
        #expect(busy["refused"]?.string == "busy")
        #expect(busy["message"]?.string?.contains("Something long") == true)
        gate.continuation.yield()
        await agent.agents.jobs.wait(for: job, upTo: .seconds(60))
        #expect(await agent.run("scan.start", ["section": "systemJunk"])["state"]?.string == "done")
    }

    @Test func theOverviewSaysWhereThingsStand() async throws {
        let agent = try AgentAtWork()
        await agent.scan(.systemJunk)
        let overview = await agent.tool("sauber_overview")
        #expect(overview["free_bytes"]?.int == 100_000_000_000)
        #expect(overview["sections"]?.array?.count == 9)
        #expect(!overview.text.contains("null"))
    }

    @Test func aLongAnswerIsCutAndSaysSo() {
        let rows = JSON.array((0..<400).map { ["path": .string(String(repeating: "x", count: 200) + "\($0)")] })
        let short = AgentService.shortened(["rows": rows, "total": 400])
        #expect(short.data.count <= AgentService.longestAnswer + 300)
        #expect(short["shortened"]?.string?.contains("rows") == true)
        #expect(short["total"]?.int == 400)
    }

    @Test func aFloodOfCallsIsRefused() async throws {
        let agent = try AgentAtWork()
        for _ in 0..<240 { _ = agent.session.calls.take() }
        #expect(await agent.tool("sauber_overview")["refused"]?.string == "too_many_requests")
    }
}

@MainActor @Suite(.serialized) struct AgentWindowTests {
    @Test func withoutAWindowTheWorkGoesOn() async throws {
        let agent = try AgentAtWork()
        let answer = await agent.tool("sauber_gui_show", ["screen": "developer"])
        #expect(answer["answer"]?.string == "no_view")
        #expect(answer["shown"]?.bool == false)
        #expect(answer["link"]?.string == "sauber://developer")
        #expect(agent.app.selection == .overview)
    }

    @Test func nothingMovesWhileThePersonIsBusy() async throws {
        let agent = try AgentAtWork()
        agent.windowIsOpen()
        agent.agents.window.hold = { _ in "the person is typing" }
        #expect(await agent.tool("sauber_gui_show", ["screen": "developer"])["answer"]?.string == "held")
        #expect(agent.app.selection == .overview)
        agent.agents.window.hold = { _ in nil }
        agent.app.showsOnboarding = true
        agent.session.navigations = AgentRate(limit: 5, seconds: 1)
        #expect(await agent.tool("sauber_gui_show", ["screen": "developer"])["answer"]?.string == "held")
        agent.app.showsOnboarding = false
        #expect(await agent.tool("sauber_gui_show", ["screen": "developer"])["answer"]?.string == "ok")
        #expect(agent.app.selection == .developer)
    }

    @Test func marksHaveLimitsAndGoAway() async throws {
        let agent = try AgentAtWork()
        agent.windowIsOpen()
        let note: JSON = ["shape": "note", "target": ["at": [0.5, 0.5]], "text": "Look"]
        let many = await agent.tool("sauber_gui_mark", ["marks": .array(Array(repeating: note, count: 13))])
        #expect(many["refused"]?.string == "bad_request")
        let marks = agent.agents.window.main.marks
        for _ in 0..<5 { await agent.tool("sauber_gui_mark", ["marks": .array(Array(repeating: note, count: 12))]) }
        #expect(marks.all.count == AgentMarks.onScreen)
        #expect(agent.agents.window.escape())
        #expect(marks.all.isEmpty)

        await agent.tool("sauber_gui_mark", ["marks": [note]])
        await agent.tool("sauber_gui_show", ["screen": "protection"])
        #expect(marks.all.isEmpty, "marks belong to the screen they were made on")

        await agent.tool("sauber_gui_mark", ["marks": [["shape": "note", "target": ["at": [0.5, 0.5]], "text": "Short", "seconds": 1]]])
        #expect(marks.all.count == 1)
        #expect(await becomes { marks.all.isEmpty })

        let lost = await agent.tool("sauber_gui_mark", ["marks": [["shape": "outline", "target": ["label": "No such button"]]]])
        #expect(lost["refused"]?.string == "not_found", "\(lost.text)")
        let long = await agent.tool("sauber_gui_mark", ["marks": [["shape": "note", "target": ["at": [0.5, 0.5]], "text": .string(String(repeating: "a", count: 201))]]])
        #expect(long["refused"]?.string == "bad_request")
    }

    @Test func escapeTwiceIsStop() async throws {
        let agent = try AgentAtWork()
        agent.windowIsOpen()
        agent.session.did("scan.start")
        let now = Date()
        #expect(!agent.agents.window.escape(now: now), "without marks the first one belongs to the window")
        #expect(agent.agents.window.escape(now: now.addingTimeInterval(0.3)))
        #expect(agent.agents.isStopped)
    }

    @Test func aLinkGoesSomewhereAndDoesNothing() async throws {
        let agent = try AgentAtWork()
        agent.app.open(URL(string: "sauber://systemjunk?kind=appCaches")!)
        #expect(agent.app.selection == .systemJunk)
        #expect(agent.app.systemJunk.selectedKind == .appCaches)
        for link in ["sauber://clean", "sauber://trash/empty", "https://example.com/developer", "sauber://startup?remove=all"] {
            agent.app.open(URL(string: link)!)
            #expect(agent.app.selection == .systemJunk || link.contains("startup"), "\(link)")
        }
        #expect(agent.app.systemJunk.phase == .idle)
    }
}

/// The whole way: a client, the relay, the socket and the app.
@MainActor @Suite(.serialized) struct AgentServerTests {
    private func start(_ agent: AgentAtWork) -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("sb-\(UInt32.random(in: .min ... .max))")
        agent.agents.endpoint = AgentEndpoint(folder: folder)
        agent.agents.requirement = nil
        // Off until someone turns it on.
        agent.agents.matchSettings()
        #expect(!agent.agents.isListening)
        agent.agents.setEnabled(true)
        return folder
    }

    private func connect(_ agents: AgentService, secret: String? = nil) throws -> AgentConnection {
        let connection = try AgentListener.connect(to: agents.endpoint.socket)
        connection.start()
        connection.send(["sauber": "hello", "wire": .count(AgentEndpoint.wireVersion), "secret": .string(secret ?? agents.currentSecret)])
        return connection
    }

    /// The next message, or nil when the other end hung up.
    private func next(_ connection: AgentConnection) async -> JSON? {
        for await line in connection.lines { return JSON.parse(line) }
        return nil
    }

    @Test func aCallOverTheSocket() async throws {
        let agent = try AgentAtWork()
        agent.app.agents.remove(agent.session)
        let folder = start(agent)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(agent.agents.isListening, "\(agent.agents.problem ?? "")")
        #expect(agent.agents.endpoint.readCatalogue() == AgentService.catalogue)

        let client = try connect(agent.agents)
        #expect(await next(client)?["sauber"] == "welcome")
        client.send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18", "clientInfo": ["name": "codex-mcp-client"]]])
        #expect(await next(client)?["result"]?["serverInfo"]?["name"] == "sauber")
        client.send(["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "sauber_overview", "arguments": [:]]])
        let answer = await next(client)
        #expect(answer?["id"] == 2)
        #expect(answer?["result"]?["structuredContent"]?["free_bytes"]?.int == 100_000_000_000)
        #expect(answer?["result"]?["isError"] == false)
        client.send(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "no_such_tool"]])
        #expect(await next(client)?["error"]?["code"]?.int == -32602)
        #expect(agent.agents.sessions.count == 1)

        // Turning the switch off sends everybody away and leaves nothing to connect to.
        agent.agents.setEnabled(false)
        #expect(await next(client)?["sauber"] == "goodbye")
        #expect(agent.agents.sessions.isEmpty)
        #expect(agent.agents.endpoint.read() == nil)
        #expect(throws: AgentLinkError.self) { try AgentListener.connect(to: agent.agents.endpoint.socket) }
    }

    @Test func aStrangerIsNotLetIn() async throws {
        let agent = try AgentAtWork()
        agent.app.agents.remove(agent.session)
        let folder = start(agent)
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = try connect(agent.agents, secret: String(repeating: "0", count: 64))
        let answer = await next(client)
        #expect(answer?["sauber"] == nil)
        #expect(answer?["message"]?.string?.contains("did not recognise") == true)
        #expect(await next(client) == nil)
        #expect(agent.agents.sessions.isEmpty)
        agent.agents.stopListening()
    }

    /// Sauber turned a change of a setting into an endless round of the same change once.
    @Test func aSettingThatIsSetToWhatItIsChangesNothing() async throws {
        let agent = try AgentAtWork()
        var changes = 0
        func watch() {
            withObservationTracking { _ = agent.app.settings.value } onChange: { MainActor.assumeIsolated { changes += 1 } }
        }
        watch()
        await agent.run("settings.set", ["changes": ["appearance": "dark"]], confirm: true)
        #expect(changes == 1)
    }
}
