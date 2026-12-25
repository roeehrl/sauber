import Foundation
import Testing
@testable import SauberCore

@Suite struct MaintenanceRunnerTests {
    // MARK: - Through the helper

    @Test func aTaskGoesToTheHelperAndIntoTheLog() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let helper = MaintenanceFakeHelper { _ in HelperReply(ok: true, output: "The volume Macintosh HD appears to be OK") }
        let context = fx.context(helper: helper)

        let outcome = await MaintenanceRunner(context: context, userID: 501).run(.verifyDisk)
        #expect(outcome == MaintenanceOutcome(ok: true, result: "No errors"))
        #expect(await helper.asked == [.verifyStartupDisk])

        let entries = await context.log.entries()
        #expect(entries.count == 1)
        #expect(entries.first?.kind == .maintenance)
        #expect(entries.first?.title == "Verify startup disk")
        #expect(entries.first?.result == "No errors")
        #expect(entries.first?.details == [ActivityDetail(path: "diskutil verifyVolume /", bytes: 0)])

        // The row then says when it ran, and the history remembers it past the log.
        #expect(MaintenanceHistory.load(context)[.verifyDisk]?.result == "No errors")
        let report = await MaintenanceScanner(context: context).scan()
        #expect(report.task(.verifyDisk)?.meta == "No errors, just now")
        #expect(report.activity.map(\.what) == ["Verify startup disk"])
    }

    @Test func eachTaskAsksTheHelperForItsOwnJob() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let helper = MaintenanceFakeHelper()
        let runner = MaintenanceRunner(context: fx.context(helper: helper), userID: 612)
        for id in [MaintenanceTaskID.thinSnapshots, .flushDNS, .reindexSpotlight, .resetPermissions, .verifyDisk] {
            #expect(await runner.run(id).ok)
        }
        #expect(await helper.asked == [
            .thinLocalSnapshots, .flushDNSCache, .reindexSpotlight, .resetHomePermissions(uid: 612), .verifyStartupDisk,
        ])
    }

    @Test func thinningSaysWhatCameBack() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let helper = MaintenanceFakeHelper { _ in HelperReply(ok: true, output: "Thinned", bytes: 21_500_000_000) }
        let context = fx.context(helper: helper)
        let outcome = await MaintenanceRunner(context: context).run(.thinSnapshots)
        #expect(outcome == MaintenanceOutcome(ok: true, result: "21.5 GB returned", bytes: 21_500_000_000))
        #expect(await context.log.entries().first?.bytes == 21_500_000_000)
    }

    @Test func aFailureIsLoggedAsOne() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let helper = MaintenanceFakeHelper { _ in
            HelperReply(ok: false, output: "killall -HUP mDNSResponder: Operation not permitted\nmore")
        }
        let context = fx.context(helper: helper)
        let outcome = await MaintenanceRunner(context: context).run(.flushDNS)
        #expect(!outcome.ok)
        #expect(outcome.started)
        #expect(outcome.result == "Failed: killall -HUP mDNSResponder: Operation not permitted")
        #expect(await context.log.entries().first?.result == outcome.result)
        #expect(MaintenanceHistory.load(context)[.flushDNS]?.ok == false)

        let report = await MaintenanceScanner(context: context).scan()
        #expect(report.task(.flushDNS)?.meta == "Failed just now")
    }

    @Test func aHelperThatBreaksOffIsLoggedAsAFailure() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let helper = MaintenanceFakeHelper { _ in throw HelperError.failed("The helper tool took too long to answer") }
        let context = fx.context(helper: helper)
        let outcome = await MaintenanceRunner(context: context).run(.reindexSpotlight)
        #expect(outcome == MaintenanceOutcome(ok: false, result: "Failed: The helper tool took too long to answer"))
        #expect(await context.log.entries().count == 1)
    }

    @Test func withoutTheHelperNothingRunsAndNothingIsLogged() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let context = AppContext.fixture(home: fx.home, root: fx.root)
        for id in MaintenanceTaskID.allCases where id.needsHelper {
            let outcome = await MaintenanceRunner(context: context).run(id)
            #expect(!outcome.ok)
            #expect(!outcome.started)
            #expect(outcome.result == "The helper tool is not installed")
        }
        #expect(await context.log.entries().isEmpty)
        #expect(!FSScan.exists(MaintenanceHistory.file(context)))
    }

    @Test func theDemoRunsNothing() async {
        let context = AppContext.demo()
        for id in MaintenanceTaskID.allCases {
            let outcome = await MaintenanceRunner(context: context).run(id)
            #expect(outcome == MaintenanceRunner.sample(id))
            #expect(outcome.ok)
        }
        #expect(await context.log.entries().isEmpty)
        #expect(!FSScan.exists(MaintenanceHistory.file(context)))
    }

    @Test func theHelpersRepliesBecomeAFewWords() {
        func words(_ id: MaintenanceTaskID, ok: Bool = true, _ output: String = "", bytes: Int64 = 0) -> String {
            MaintenanceRunner.interpret(id, HelperReply(ok: ok, output: output, bytes: bytes)).result
        }
        #expect(words(.thinSnapshots, bytes: 0) == "Nothing to return")
        #expect(words(.thinSnapshots, bytes: 3_400_000_000) == "3.4 GB returned")
        #expect(words(.flushDNS) == "Flushed")
        #expect(words(.reindexSpotlight, "/:\n\tIndexing enabled.") == "Rebuilding started")
        #expect(words(.resetPermissions) == "Reset")
        #expect(words(.verifyDisk, "Started file system verification\nThe volume appears to be OK") == "No errors")
        // diskutil's verdict is its "Error: " line, wherever it stands.
        #expect(words(.verifyDisk, ok: false, "Started file system verification on disk3s1\nError: -69845: File system verify or repair failed")
            == "Failed: -69845: File system verify or repair failed")
        #expect(words(.verifyDisk, ok: false, "Started file system verification on disk3s1\nError: -69845: File system verify or repair failed\nUnderlying error: 8: POSIX reports: Exec format error")
            == "Failed: -69845: File system verify or repair failed")
        #expect(words(.verifyDisk, ok: false, "Started\ndiskutil took too long and was stopped") == "Failed: diskutil took too long and was stopped")
        #expect(words(.flushDNS, ok: false, "") == "Failed")
        #expect(words(.resetPermissions, ok: false, "Refused: User 0 is a system account") == "Failed: Refused: User 0 is a system account")
        #expect(words(.reindexSpotlight, ok: false, String(repeating: "x", count: 500)).count < 160)
        #expect(MaintenanceRunner.interpret(.thinSnapshots, HelperReply(ok: true, bytes: 2_147_483_648), units: .binary).result == "2.0 GB returned")
    }

    // MARK: - Quick Look, through the clean engine

    /// A stand-in `qlmanage` that empties the stand-in thumbnail cache when asked to.
    private func quickLook(_ fx: MaintenanceFixture, status: Int = 0) throws -> (context: AppContext, cache: URL) {
        let cache = try #require(MaintenanceRunner.quickLookCacheFolders(fx.env).first)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 300_000).write(to: cache.appendingPathComponent("thumbnails.data"))
        try Data(repeating: 2, count: 20_000).write(to: cache.appendingPathComponent("index.sqlite"))
        let tool = try fx.tool("/tools/qlmanage", body: "if [ \"$2\" = cache ]; then rm -f '\(cache.path)'/*; fi", status: status)
        let context = AppContext.fixture(home: fx.home, root: fx.root, tools: [tool.deletingLastPathComponent()])
        return (context, cache)
    }

    @Test func resettingQuickLookRunsBothCommandsAndClearsTheCache() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let (context, cache) = try quickLook(fx)
        try fx.file("/Users/tester/Documents/thesis.txt")

        let outcome = await MaintenanceRunner(context: context).run(.resetQuickLook)
        #expect(outcome.ok)
        #expect(outcome.started)
        #expect(outcome.result == "Reset")
        #expect(outcome.bytes >= 320_000)
        #expect(fx.calls("qlmanage") == ["-r cache", "-r"])
        #expect(FSScan.children(cache).isEmpty)
        #expect(FSScan.exists(cache))
        #expect(fx.exists("/Users/tester/Documents/thesis.txt"))

        // The log has the engine's record of what went and the task's own entry; "Recent
        // activity" shows the task once.
        let entries = await context.log.entries()
        #expect(Set(entries.map(\.title)) == ["Reset Quick Look cache", MaintenanceReport.quickLookEngineTitle])
        #expect(entries.first { $0.kind == .maintenance }?.result == "Reset")
        #expect(entries.first { $0.kind == .maintenance }?.details.map(\.path) == ["qlmanage -r cache", "qlmanage -r"])
        let report = await MaintenanceScanner(context: context).scan()
        #expect(report.activity.map(\.what) == ["Reset Quick Look cache"])
        #expect(report.task(.resetQuickLook)?.meta == "Last run just now")
    }

    @Test func aQuickLookResetThatFailsSaysSo() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let (context, _) = try quickLook(fx, status: 3)
        let outcome = await MaintenanceRunner(context: context).run(.resetQuickLook)
        #expect(!outcome.ok)
        #expect(outcome.started)
        #expect(outcome.result.hasPrefix("Failed: qlmanage ended with status 3"))
        #expect(await context.log.entries().contains { $0.kind == .maintenance && $0.result == outcome.result })
    }

    @Test func withoutQlmanageNothingRuns() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let context = AppContext.fixture(home: fx.home, root: fx.root)
        let outcome = await MaintenanceRunner(context: context).run(.resetQuickLook)
        #expect(outcome == MaintenanceOutcome(ok: false, result: "Not run: qlmanage is not installed", started: false))
        #expect(!(await context.log.entries()).contains { $0.kind == .maintenance })
    }

    @Test func quickLookIsResetByTheToolThatOwnsIt() {
        let requests = MaintenanceRunner.quickLookRequests(.fixture(home: URL(fileURLWithPath: "/tmp/sauber-none/home")))
        #expect(requests.map(\.method) == [
            .command(tool: "qlmanage", arguments: ["-r", "cache"]), .command(tool: "qlmanage", arguments: ["-r"]),
        ])
        #expect(requests.allSatisfy { $0.section == .maintenance })
        #expect(CleanEngine.allowedTools.contains("qlmanage"))
        #expect(requests[0].paths.first?.lastPathComponent == "com.apple.QuickLook.thumbnailcache")
        #expect(requests[1].paths.isEmpty)
    }
}
