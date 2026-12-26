import Foundation
import Testing
@testable import SauberCore

@Suite struct InUseTests {
    private func request(_ id: String, _ paths: [URL], _ method: CleanMethod = .delete) -> CleanRequest {
        CleanRequest(id: id, section: .developer, title: id, paths: paths, method: method)
    }

    @Test func whatARunningProgramNamesIsHeldBack() throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let old = try fx.folder("tools/versions/1.0")
        let older = try fx.folder("tools/versions/0.9")
        let cache = try fx.folder("Library/Caches/com.example.app")
        let running = [
            "/sbin/launchd",
            "\(old.path)/bin/agent --serve",
            // Another folder whose name only starts the same.
            "/usr/bin/tool --cache \(cache.path)2/data",
        ]
        let (free, held) = InUse.check(
            [request("versions", [old, older]), request("cache", [cache]), request("one", [old])],
            running: running, env: fx.context.env)
        #expect(free.map(\.id) == ["versions", "cache"])
        #expect(free.first?.paths == [older])
        #expect(held.map(\.id) == ["versions", "one"])
        #expect(held.first?.skipped == "1 of 2 are used by a running program")
        #expect(held.last?.skipped == "a running program is using it")
    }

    @Test func thePathMayEndTheLineOrDifferInCase() throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.folder("Library/Caches/com.example.app")
        for line in ["tool \(cache.path)", "tool --dir=\(cache.path.uppercased())/x", "tool \"\(cache.path)\" -v"] {
            let (free, held) = InUse.check([request("c", [cache])], running: [line], env: fx.context.env)
            #expect(free.isEmpty, "\(line)")
            #expect(held.count == 1)
        }
    }

    @Test func gradlesFolderWaitsForGradle() throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let gradle = try fx.folder(".gradle/caches"), go = try fx.folder("Library/Caches/go-build")
        let requests = [request("gradle", [gradle], .deleteContents), request("go", [go], .deleteContents)]
        let daemon = "/usr/bin/java -Xmx512m org.gradle.launcher.daemon.bootstrap.GradleDaemon 9.2"

        let busy = InUse.check(requests, running: [daemon], env: fx.context.env)
        #expect(busy.free.map(\.id) == ["go"])
        #expect(busy.held.map(\.skipped) == ["Gradle is running"])

        let quiet = InUse.check(requests, running: ["/sbin/launchd"], env: fx.context.env)
        #expect(quiet.free.count == 2)
        #expect(quiet.held.isEmpty)
    }

    @Test func whenTheProgramsCannotBeListedNothingIsRemovedByHand() throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.folder("Library/Caches/com.example.app")
        let (free, held) = InUse.check(
            [request("cache", [cache]), request("go", [cache], .command(tool: "go", arguments: ["clean", "-cache"]))],
            running: nil, env: fx.context.env)
        // The owning tool looks after its own cache.
        #expect(free.map(\.id) == ["go"])
        #expect(held.map(\.skipped) == ["Sauber could not list the running programs"])
    }

    @Test func aStandInSystemRunsNothing() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        #expect(await InUse.runningCommands(fx.context.env) == [])
        #expect(await InUse.runningCommands(.demo()) == [])
    }
}
