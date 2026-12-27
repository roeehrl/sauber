import Foundation
import Synchronization
import Testing
@testable import SauberCore

/// Stop, as the person asks for it from the window: the item in hand is finished, nothing
/// more is begun, and what the engine reports while it works.
@Suite struct CleanStopTests {
    private func engine(_ h: TestHome, tools: [URL] = []) -> CleanEngine {
        let context = h.context(tools: tools)
        return CleanEngine(
            env: context.env, journal: context.journal, log: context.log,
            moveToTrash: CleanEngine.fixtureTrash(home: h.home), exclusions: { [] })
    }

    private func request(_ id: String, _ paths: [URL], _ method: CleanMethod = .delete) -> CleanRequest {
        CleanRequest(id: id, section: .systemJunk, title: id, paths: paths, method: method)
    }

    @Test func progressNamesTheFolderInHandAndWhatIsFreedSoFar() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/one/a.bin")
        try h.file("Library/Caches/two/a.bin")
        let seen = Mutex<[CleanProgress]>([])
        let requests = [request("first", [h.url("Library/Caches/one"), h.url("Library/Caches/two")])]
        let summary = await engine(h).run(requests) { p in seen.withLock { $0.append(p) } }
        let all = seen.withLock { $0 }
        #expect(all.compactMap(\.path) == ["~/Library/Caches/one", "~/Library/Caches/two"])
        // By the second folder, the first one's bytes are counted.
        let second = try #require(all.first { $0.path == "~/Library/Caches/two" })
        #expect(second.freedBytes > 0 && second.freedBytes < summary.freedBytes)
        #expect(all.last?.done == 1 && all.last?.freedBytes == summary.freedBytes)
    }

    @Test func afterStopNothingMoreIsBegun() async throws {
        let h = try TestHome()
        defer { h.remove() }
        for name in ["one", "two", "three"] { try h.file("Library/Caches/\(name)/a.bin") }
        let stop = CleanStop()
        let requests = ["one", "two", "three"].map { request($0, [h.url("Library/Caches/" + $0)]) }
        // Stop is asked as soon as the first request is in hand.
        let summary = await engine(h).run(requests, stop: stop) { p in
            if p.path != nil { stop.stop() }
        }
        #expect(!h.exists("Library/Caches/one"), "the item in hand is finished")
        #expect(h.exists("Library/Caches/two/a.bin") && h.exists("Library/Caches/three/a.bin"))
        #expect(summary.outcomes.map(\.id) == ["one"])
    }

    @Test func aToolThatIsRunningIsNotCutShort() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/go-build/a.bin")
        try h.file("Library/Caches/next/a.bin")
        // The tool takes a moment, then removes its cache.
        try h.script("/bin/go", "sleep 0.4; rm -rf '\(h.url("Library/Caches/go-build").path)'")
        let stop = CleanStop()
        let requests = [
            request("tool", [h.url("Library/Caches/go-build")], .command(tool: "go", arguments: ["clean", "-cache"])),
            request("next", [h.url("Library/Caches/next")]),
        ]
        let summary = await engine(h, tools: [h.url("/bin")]).run(requests, stop: stop) { p in
            if p.path != nil { stop.stop() }
        }
        #expect(!h.exists("Library/Caches/go-build"), "the tool ran to its end")
        #expect(summary.outcomes.first?.skipped == nil && summary.outcomes.first?.failures.isEmpty == true)
        #expect(h.exists("Library/Caches/next/a.bin"), "nothing was begun after it")
        #expect(summary.outcomes.count == 1)
    }
}
