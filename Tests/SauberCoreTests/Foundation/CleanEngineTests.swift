import Foundation
import Testing
@testable import SauberCore

@Suite struct CleanEngineTests {
    private func request(_ id: String, _ paths: [URL], _ method: CleanMethod, closed: [String] = []) -> CleanRequest {
        CleanRequest(id: id, section: .systemJunk, title: id, paths: paths, method: method, requiresClosedApps: closed)
    }

    @Test func deleteRemovesTheFolderAndCountsWhatItFreed() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/com.example/a.bin", bytes: 8192)
        try h.file("Library/Caches/com.example/sub/b.bin", bytes: 8192)
        let target = h.url("Library/Caches/com.example")
        let summary = await h.context.engine.run([request("cache", [target], .delete)])
        #expect(!h.exists("Library/Caches/com.example"))
        #expect(summary.removedItems == 2)
        #expect(summary.freedBytes >= 16_384)
        #expect(summary.outcomes.first?.failures.isEmpty == true)
    }

    @Test func deleteContentsKeepsTheFolder() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/com.example/a.bin")
        try h.file("Library/Caches/com.example/sub/b.bin")
        _ = await h.context.engine.run([request("cache", [h.url("Library/Caches/com.example")], .deleteContents)])
        #expect(h.exists("Library/Caches/com.example"))
        #expect(!h.exists("Library/Caches/com.example/a.bin"))
        #expect(!h.exists("Library/Caches/com.example/sub"))
    }

    @Test func aFolderThatIsALinkIsNeverEmptied() async throws {
        let h = try TestHome()
        defer { h.remove() }
        // DerivedData moved to another disk, with a link left in its place.
        try h.file("Archive/DerivedData/keep.o")
        try h.folder("Library/Developer/Xcode")
        let link = h.url("Library/Developer/Xcode/DerivedData")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: h.url("Archive/DerivedData"))
        let summary = await h.context.engine.run([request("dd", [link], .deleteContents)])
        #expect(h.exists("Archive/DerivedData/keep.o"))
        #expect(summary.removedItems == 0)
        #expect(summary.outcomes.first?.failures.count == 1)
    }

    @Test func emptyingAFolderLeavesProtectedChildren() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/com.example/disk.qcow2")
        try h.file("Library/Caches/com.example/a.bin")
        _ = await h.context.engine.run([request("c", [h.url("Library/Caches/com.example")], .deleteContents)])
        #expect(h.exists("Library/Caches/com.example/disk.qcow2"))
        #expect(!h.exists("Library/Caches/com.example/a.bin"))
    }

    @Test func anExclusionInsideAFolderProtectsTheFolder() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/com.example/keep/a.bin")
        let context = h.context
        context.settings.update { $0.exclusions = ["~/Library/Caches/com.example/keep"] }
        let summary = await context.engine.run([request("c", [h.url("Library/Caches/com.example")], .delete)])
        #expect(h.exists("Library/Caches/com.example/keep/a.bin"))
        #expect(summary.outcomes.first?.failures.count == 1)
    }

    @Test func cachesGoToTheTrashWhenSettingsSaySo() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/com.example/a.bin")
        let context = h.context
        context.settings.update { $0.cacheRemoval = .trash }
        _ = await context.engine.run([request("c", [h.url("Library/Caches/com.example")], .delete)])
        #expect(!h.exists("Library/Caches/com.example"))
        #expect(h.exists(".Trash/com.example/a.bin"))
        // Emptying the Trash still empties it.
        _ = await context.engine.run([request("t", [h.url(".Trash")], .deleteContents)])
        #expect(!h.exists(".Trash/com.example"))
    }

    @Test func trashMovesTheFileAndRemembersWhereItWas() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let file = try h.file("Downloads/old.iso", bytes: 10_000)
        let context = h.context
        let summary = await context.engine.run([request("old", [file], .trash)])
        #expect(!h.exists("Downloads/old.iso"))
        #expect(h.exists(".Trash/old.iso"))
        #expect(summary.removedItems == 1)
        let restorable = await context.journal.restorable()
        #expect(restorable.count == 1)
        try await context.journal.putBack(restorable[0].id)
        #expect(h.exists("Downloads/old.iso"))
    }

    @Test func aDryRunChangesNothing() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/com.example/a.bin", bytes: 8192)
        let context = h.context
        let summary = await context.engine.run([request("cache", [h.url("Library/Caches/com.example")], .delete)], dryRun: true)
        #expect(h.exists("Library/Caches/com.example/a.bin"))
        #expect(summary.dryRun)
        #expect(summary.freedBytes >= 8192)
        #expect(await context.log.entries().isEmpty)
    }

    @Test func nothingIsRemovedWhileTheAppIsOpen() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Developer/Xcode/DerivedData/Proj/a.o")
        let context = h.context(running: ["com.apple.dt.Xcode"])
        let summary = await context.engine.run([
            request("dd", [h.url("Library/Developer/Xcode/DerivedData")], .deleteContents, closed: ["com.apple.dt.Xcode"])
        ])
        #expect(h.exists("Library/Developer/Xcode/DerivedData/Proj/a.o"))
        #expect(summary.outcomes.first?.skipped == "Xcode is open")
        #expect(summary.freedBytes == 0)
    }

    @Test func aProtectedPathIsRefusedAndReported() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let key = try h.file("Library/Keychains/login.keychain-db")
        let summary = await h.context.engine.run([request("bad", [key], .delete)])
        #expect(h.exists("Library/Keychains/login.keychain-db"))
        #expect(summary.freedBytes == 0)
        #expect(summary.outcomes.first?.failures.count == 1)
    }

    @Test func oneBadPathDoesNotStopTheOthers() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let key = try h.file("Library/Keychains/login.keychain-db")
        try h.file("Library/Caches/com.example/a.bin")
        _ = await h.context.engine.run([
            request("bad", [key], .delete),
            request("good", [h.url("Library/Caches/com.example")], .delete),
        ])
        #expect(h.exists("Library/Keychains/login.keychain-db"))
        #expect(!h.exists("Library/Caches/com.example"))
    }

    @Test func aToolThatIsNotOnTheListIsNeverStarted() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/com.example/a.bin")
        let summary = await h.context(tools: [URL(fileURLWithPath: "/bin")]).engine.run([
            request("rm", [h.url("Library/Caches/com.example")], .command(tool: "rm", arguments: ["-rf", h.home.path]))
        ])
        #expect(h.exists("Library/Caches/com.example/a.bin"))
        #expect(summary.outcomes.first?.skipped != nil)
    }

    @Test func aCleanIsWrittenToTheLogWithEveryPath() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/com.example/a.bin")
        let context = h.context
        _ = await context.engine.run([request("cache", [h.url("Library/Caches/com.example")], .delete)])
        let entries = await context.log.entries()
        #expect(entries.count == 1)
        #expect(entries.first?.kind == .clean)
        #expect(entries.first?.details.first?.path == "~/Library/Caches/com.example")
    }

    @Test func theDemoNeverTouchesTheDisk() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/com.example/a.bin")
        var env = h.env
        env.isDemo = true
        let engine = CleanEngine(env: env, journal: TrashJournal(file: nil), log: ActivityLog(directory: nil))
        let summary = await engine.run([request("cache", [h.url("Library/Caches/com.example")], .delete)])
        #expect(h.exists("Library/Caches/com.example/a.bin"))
        #expect(summary.freedBytes == 0)
    }
}

@Suite struct RuleEvaluatorTests {
    private func rule(_ targets: [RuleTarget], method: CleanMethod = .deleteContents, closed: [String] = [],
                      minAge: Int? = nil, fold: Int64 = 0) -> Rule {
        Rule(id: "test.rule", section: .systemJunk, group: "g", title: "Test", targets: targets, method: method,
             why: "why", whatHappens: "what", requiresClosedApps: closed, minimumAgeDays: minAge, foldBelowBytes: fold)
    }

    @Test func aPathRuleBecomesOneRowWithItsSize() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file(".gradle/caches/modules/a.jar", bytes: 20_000)
        let items = RuleEvaluator(env: h.env).evaluate(rule([.path("~/.gradle/caches")]))
        #expect(items.count == 1)
        #expect(items[0].evidence == "~/.gradle/caches")
        #expect(items[0].bytes >= 20_000)
        #expect(items[0].selected)
    }

    @Test func missingOrEmptyDataGivesNoRow() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.folder(".npm/_cacache")
        let ev = RuleEvaluator(env: h.env)
        #expect(ev.evaluate(rule([.path("~/.gradle/caches")])).isEmpty)
        #expect(ev.evaluate(rule([.path("~/.npm/_cacache")])).isEmpty)
    }

    @Test func childrenBecomeRowsBiggestFirstAndSmallOnesFold() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Logs/Big/a.log", bytes: 400_000)
        try h.file("Library/Logs/Medium/a.log", bytes: 200_000)
        try h.file("Library/Logs/tiny1.log", bytes: 1000)
        try h.file("Library/Logs/tiny2.log", bytes: 1000)
        let items = RuleEvaluator(env: h.env).evaluate(rule([.children("~/Library/Logs")], fold: 100_000))
        #expect(items.map(\.title) == ["Big", "Medium", "2 smaller items"])
        #expect(items[2].paths.count == 2)
        // A child is removed whole.
        #expect(items[0].method == .delete)
    }

    @Test func onlyOldChildrenWhenTheRuleAsksForAge() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Logs/old.log", daysOld: 30)
        try h.file("Library/Logs/new.log", daysOld: 1)
        let items = RuleEvaluator(env: h.env).evaluate(rule([.children("~/Library/Logs")], minAge: 7))
        #expect(items.map(\.title) == ["old.log"])
    }

    @Test func excludedPathsAreSkipped() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/keep-me/a.bin")
        try h.file("Library/Caches/other/a.bin")
        let ev = RuleEvaluator(env: h.env, exclusions: ["~/Library/Caches/keep-me"])
        #expect(ev.evaluate(rule([.children("~/Library/Caches")])).map(\.title) == ["other"])
    }

    @Test func aRowIsBlockedAndUnselectedWhileItsAppIsOpen() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Developer/Xcode/DerivedData/P/a.o")
        let env = h.context(running: ["com.apple.dt.Xcode"]).env
        let items = RuleEvaluator(env: env).evaluate(rule([.path("~/Library/Developer/Xcode/DerivedData")], closed: ["com.apple.dt.Xcode"]))
        #expect(items.first?.blocked == "Xcode is open")
        #expect(items.first?.selected == false)
    }

    @Test func protectedPlacesNeverBecomeRows() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Keychains/login.keychain-db")
        let items = RuleEvaluator(env: h.env).evaluate(rule([.children("~/Library/Keychains")], method: .delete))
        #expect(items.isEmpty)
    }
}
