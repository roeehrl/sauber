import Foundation
import Testing
@testable import SauberCore

/// A clean that is stopped (Control-C) while it measures. The engine asks for the exclusions
/// just before it measures something, which is where these tests stop it.
@Suite struct StoppedCleanTests {
    private func engine(_ h: TestHome, tools: [URL] = [], stopAt: Int) -> CleanEngine {
        let context = h.context(tools: tools)
        let calls = CallCounter()
        return CleanEngine(
            env: context.env, journal: context.journal, log: context.log,
            moveToTrash: CleanEngine.fixtureTrash(home: h.home),
            exclusions: {
                if calls.next() == stopAt { withUnsafeCurrentTask { $0?.cancel() } }
                return []
            })
    }

    private func request(_ paths: [URL], _ method: CleanMethod) -> CleanRequest {
        CleanRequest(id: "r", section: .systemJunk, title: "r", paths: paths, method: method)
    }

    @Test(arguments: [CleanMethod.delete, .trash])
    func whatWasBeingMeasuredIsNotRemoved(method: CleanMethod) async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/one/a.bin")
        try h.file("Library/Caches/two/a.bin")
        try h.file("Library/Caches/three/a.bin")
        let engine = engine(h, stopAt: 2)
        let requests = [request(["one", "two", "three"].map { h.url("Library/Caches/" + $0) }, method)]
        let summary = await Task { await engine.run(requests) }.value
        #expect(!h.exists("Library/Caches/one"))
        #expect(h.exists("Library/Caches/two/a.bin"))
        #expect(h.exists("Library/Caches/three/a.bin"))
        #expect(summary.removedItems == 1)
        // What was removed before the stop is in the log.
        #expect(await engine.log.entries().first?.details.map(\.path) == ["~/Library/Caches/one"])
    }

    @Test func aToolIsNotStarted() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/go-build/a.bin")
        try h.script("/bin/go", "rm -rf '\(h.url("Library/Caches/go-build").path)'")
        let engine = engine(h, tools: [h.url("/bin")], stopAt: 1)
        let requests = [request([h.url("Library/Caches/go-build")], .command(tool: "go", arguments: ["clean", "-cache"]))]
        let summary = await Task { await engine.run(requests) }.value
        #expect(h.exists("Library/Caches/go-build/a.bin"))
        #expect(summary.outcomes.first?.skipped == "Stopped")
        #expect(summary.freedBytes == 0)
    }
}

private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}
