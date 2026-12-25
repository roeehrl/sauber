import Foundation
import Testing
@testable import SauberCore

@Suite struct ScheduledNoticeTests {
    private func result(
        safe: Int64 = 0, free: Int64 = 194_800_000_000, startup: Attention? = nil, protection: Attention? = nil
    ) -> ScanResult {
        ScanResult(
            version: "1.4.2", date: Date(timeIntervalSince1970: 1_798_191_720), seconds: 12,
            volume: VolumeInfo(name: "Macintosh HD", totalBytes: 994_700_000_000, freeBytes: free),
            sections: [
                SectionSummary(section: .systemJunk, title: "System Junk",
                               totals: SectionTotals(foundBytes: safe, safeBytes: safe), headline: ""),
                SectionSummary(section: .startup, title: "Startup Items", totals: .zero, headline: "", attention: startup),
                SectionSummary(section: .protection, title: "Protection", totals: .zero, headline: "", attention: protection),
            ])
    }

    @Test func nothingToSayMeansNoNotice() {
        #expect(ScheduledNotice.compose(result: result(), settings: SauberSettings()) == nil)
        // A few megabytes are not worth a notification.
        #expect(ScheduledNotice.compose(result: result(safe: 300_000_000), settings: SauberSettings()) == nil)
        // A calm flag is not news.
        let calm = result(startup: Attention("14 items"), protection: Attention("Clear", tone: .accent))
        #expect(ScheduledNotice.compose(result: calm, settings: SauberSettings()) == nil)
    }

    @Test func spaceToClearIsTheHeadline() {
        let notice = ScheduledNotice.compose(result: result(safe: 41_600_000_000), settings: SauberSettings())
        #expect(notice == ScheduledNotice(title: "41.6 GB is safe to clear", body: "Open Sauber to see the details."))
    }

    @Test func lowSpaceIsSaidWhenSettingsAskForIt() {
        var settings = SauberSettings()
        let low = result(free: 12_100_000_000)
        #expect(ScheduledNotice.compose(result: low, settings: settings)?.title == "Macintosh HD has 12.1 GB free")

        settings.warnWhenSpaceIsLow = false
        #expect(ScheduledNotice.compose(result: low, settings: settings) == nil)

        settings.warnWhenSpaceIsLow = true
        settings.lowSpaceBytes = 5_000_000_000
        #expect(ScheduledNotice.compose(result: low, settings: settings) == nil)
    }

    @Test func whatTheChecksFlagFollowsTheHeadline() {
        let r = result(
            safe: 41_600_000_000, free: 12_100_000_000, startup: Attention("2 new", tone: .amber),
            protection: Attention("1 threat", tone: .red))
        let notice = ScheduledNotice.compose(result: r, settings: SauberSettings())
        #expect(notice?.title == "41.6 GB is safe to clear")
        #expect(notice?.body == "Macintosh HD has 12.1 GB free. Startup Items: 2 new. Protection: 1 threat.")
    }

    @Test func aFlagAloneIsEnoughForANotice() {
        let notice = ScheduledNotice.compose(result: result(startup: Attention("2 new", tone: .amber)), settings: SauberSettings())
        #expect(notice == ScheduledNotice(title: "Startup Items: 2 new", body: "Open Sauber to see the details."))
    }

    @Test func afterACleanItSaysWhatWasCleared() {
        let cleaned = CleanSummary(freedBytes: 41_600_000_000, removedItems: 388, outcomes: [
            CleanOutcome(id: "a", section: .developer, title: "DerivedData", freedBytes: 41_600_000_000, removedItems: 388),
            CleanOutcome(id: "b", section: .systemJunk, title: "Logs", failures: ["~/Library/Logs/x: in use", "~/Library/Logs/y: in use"]),
        ])
        // The disk was low before the clean and is not after it.
        let r = result(safe: 41_600_000_000, free: 12_100_000_000)
        let notice = ScheduledNotice.compose(result: r, cleaned: cleaned, settings: SauberSettings())
        #expect(notice?.title == "Sauber cleared 41.6 GB")
        #expect(notice?.body == "2 things could not be removed.")
    }

    @Test func movedToTheTrashIsNotFreeSpace() {
        var settings = SauberSettings()
        settings.cacheRemoval = .trash
        let cleaned = CleanSummary(freedBytes: 41_600_000_000, removedItems: 388)
        let notice = ScheduledNotice.compose(
            result: result(safe: 41_600_000_000, free: 12_100_000_000), cleaned: cleaned, settings: settings)
        #expect(notice?.title == "Sauber cleared 41.6 GB")
        #expect(notice?.body == "Files went to the Trash. Macintosh HD has 12.1 GB free.")
    }

    @Test func aDryRunOrAnEmptyCleanIsNotReportedAsCleared() {
        let r = result(safe: 41_600_000_000)
        let rehearsal = CleanSummary(freedBytes: 41_600_000_000, removedItems: 388, dryRun: true)
        #expect(ScheduledNotice.compose(result: r, cleaned: rehearsal, settings: SauberSettings())?.title == "41.6 GB is safe to clear")
        #expect(ScheduledNotice.compose(result: r, cleaned: .nothing, settings: SauberSettings())?.title == "41.6 GB is safe to clear")
    }

    @Test func sizesFollowTheUnitsInSettings() {
        var settings = SauberSettings()
        settings.units = .binary
        let notice = ScheduledNotice.compose(result: result(safe: 41_600_000_000), settings: settings)
        #expect(notice?.title == "38.7 GB is safe to clear")
    }

    @Test func theRecordIsSavedAndReadBack() throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let context = fx.context
        #expect(ScheduledScanRecord.read(context) == nil)

        let notice = ScheduledNotice(title: "41.6 GB is safe to clear", body: "Startup Items: 2 new.")
        let first = ScheduledScanRecord(result: result(safe: 41_600_000_000), notice: notice)
        try first.write(context)
        let back = try #require(ScheduledScanRecord.read(context))
        #expect(back.result == first.result)
        #expect(back.notice == notice)
        #expect(back.cleaned == nil)

        // The next scan's record replaces it.
        try ScheduledScanRecord(result: result(safe: 1_000_000_000)).write(context)
        #expect(ScheduledScanRecord.read(context)?.result.safeBytes == 1_000_000_000)
        #expect(FSScan.children(context.paths.state).map(\.lastPathComponent) == ["scheduled-scan.json"])
    }

    @Test func aRecordThatCannotBeReadIsTreatedAsMissing() throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let context = fx.context
        try FileManager.default.createDirectory(at: context.paths.state, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: ScheduledScanRecord.file(context))
        #expect(ScheduledScanRecord.read(context) == nil)
    }
}

@Suite struct CLITextTests {
    @Test func tablesLineUp() {
        let lines = TextTable.render(
            [["Name", "Size", "Note"], ["a", "1.2 GB", "first"], ["longer name", "24 KB", ""]], rightAligned: [1], indent: "  ")
        #expect(lines == [
            "  Name           Size  Note",
            "  a            1.2 GB  first",
            "  longer name   24 KB",
        ])
        #expect(TextTable.render([]).isEmpty)
    }

    @Test func durationsAndCounts() {
        #expect(CLIText.duration(0.42) == "0.4 s")
        #expect(CLIText.duration(38.4) == "38 s")
        #expect(CLIText.duration(-1) == "0.0 s")
        #expect(CLIText.items(1) == "1 item")
        #expect(CLIText.items(3_412) == "3,412 items")
    }

    @Test func aScanThatFoundNothingSaysSo() {
        let result = ScanResult(
            version: "1.4.2", date: Date(timeIntervalSince1970: 0), seconds: 2,
            volume: VolumeInfo(name: "Macintosh HD", totalBytes: 500_000_000_000, freeBytes: 250_000_000_000),
            sections: [SectionSummary(section: .developer, title: "Developer", totals: .zero, headline: "")])
        let lines = CLIText.scan(result)
        #expect(lines.first == "Macintosh HD: 250.0 GB free of 500.0 GB")
        #expect(lines.last == "Nothing to clear. Scanned in 2.0 s.")
        #expect(!lines.contains { $0.contains("sauber clean") })
    }

    @Test func worthALookAloneDoesNotSuggestCleaning() {
        let result = ScanResult(
            version: "1.4.2", date: Date(timeIntervalSince1970: 0), seconds: 20,
            volume: .demo,
            sections: [SectionSummary(
                section: .largeFiles, title: "Large & Old Files",
                totals: SectionTotals(foundBytes: 22_400_000_000, reviewBytes: 22_400_000_000, items: 41), headline: "41 files")])
        let lines = CLIText.scan(result)
        #expect(lines.last == "22.4 GB is worth a look. Scanned in 20 s.")
    }

    @Test func aCleanListsEveryOutcome() {
        let summary = CleanSummary(freedBytes: 3_300_000_000, removedItems: 3_752, outcomes: [
            CleanOutcome(id: "a", section: .systemJunk, title: "User logs", freedBytes: 1_200_000_000, removedItems: 340),
            CleanOutcome(id: "b", section: .developer, title: "Go build cache", freedBytes: 2_100_000_000, removedItems: 3_412),
            CleanOutcome(id: "c", section: .developer, title: "DerivedData", skipped: "Xcode is open"),
            CleanOutcome(id: "d", section: .systemJunk, title: "App caches", freedBytes: 0, removedItems: 0, failures: ["x: denied"]),
        ], seconds: 12)
        #expect(CLIText.clean(summary) == [
            "Removed:",
            "  System Junk  User logs       1.2 GB  340 items",
            "  Developer    Go build cache  2.1 GB  3,412 items",
            "  Developer    DerivedData          –  skipped: Xcode is open",
            "  System Junk  App caches        0 KB  could not be removed",
            "Freed 3.3 GB, 3,752 items, in 12 s.",
        ])
        #expect(CLIText.failures(summary) == ["App caches: x: denied"])

        var rehearsal = summary
        rehearsal.dryRun = true
        let lines = CLIText.clean(rehearsal)
        #expect(lines.first == "Would remove (nothing has been changed):")
        #expect(lines.suffix(2) == ["Would free 3.3 GB in 3,752 items.", "Run \"sauber clean --yes\" to remove it."])
    }

    @Test func aCleanIntoTheTrashDoesNotClaimFreeSpace() {
        let summary = CleanSummary(freedBytes: 1_200_000_000, removedItems: 340, outcomes: [
            CleanOutcome(id: "a", section: .systemJunk, title: "User logs", freedBytes: 1_200_000_000, removedItems: 340),
        ], seconds: 12)
        #expect(CLIText.clean(summary, toTrash: true).suffix(2) == [
            "Cleared 1.2 GB, 340 items, in 12 s.",
            "Files go to the Trash, as Settings says. The space is free once the Trash is emptied.",
        ])
    }

    @Test func fileNamesCannotSteerTheTerminal() {
        #expect(CLIText.plain("a\u{1B}[2Kb\nc") == "a?[2Kb?c")
        #expect(CLIText.plain("~/Library/Caches/Größe 日本") == "~/Library/Caches/Größe 日本")
        #expect(TextTable.render([["x\ry", "1"]]) == ["x?y  1"])
    }

    @Test func jsonHasSortedKeysAndPlainDates() {
        let text = CLIText.json(ScheduledNotice(title: "a/b", body: "c"))
        #expect(text == "{\n  \"body\" : \"c\",\n  \"title\" : \"a/b\"\n}")
        let dated = CLIText.json(["at": Date(timeIntervalSince1970: 0)])
        #expect(dated.contains("\"1970-01-01T00:00:00Z\""))
    }
}
