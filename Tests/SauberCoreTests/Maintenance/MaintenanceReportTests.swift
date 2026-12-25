import Foundation
import Testing
@testable import SauberCore

@Suite struct MaintenanceReportTests {
    @Test func theSampleDataIsTheMockup() {
        let report = MaintenanceReport.demo()

        #expect(report.figure == "6 tasks")
        #expect(report.headline == "6 tasks")
        #expect(report.totals == SectionTotals(foundBytes: 0, safeBytes: 0, reviewBytes: 0, items: 6))
        #expect(report.attention == nil)
        #expect(report.helper == .installed)
        #expect(report.logRetentionDays == 30)

        #expect(report.tasks.map(\.title) == [
            "Thin local snapshots", "Flush DNS cache", "Reindex Spotlight", "Reset home folder permissions",
            "Verify startup disk", "Reset Quick Look cache",
        ])
        #expect(report.tasks.map(\.text) == [
            "3 Time Machine snapshots hold 21.5 GB. macOS drops them within a day; this returns the space now.",
            "For when a site that works everywhere else will not load here.",
            "For when search misses files you know exist. Rebuilding runs in the background and can take hours.",
            "For when apps cannot save into folders you own.",
            "A read-only First Aid check of Macintosh HD. The Mac pauses briefly while it runs.",
            "For when previews or thumbnails are blank or out of date.",
        ])
        #expect(report.tasks.map(\.meta) == [
            "Frees up to 21.5 GB", "Never run", "Last run 4 months ago", "Never run", "No errors, 2 months ago", "Never run",
        ])
        // Every task but the last is marked with a lock; only the first has something to give back.
        #expect(report.tasks.map(\.needsHelper) == [true, true, true, true, true, false])
        #expect(report.tasks.map(\.highlighted) == [true, false, false, false, false, false])

        #expect(report.activity.map(\.when) == ["Today, 09:41", "18 Dec", "24 Oct"])
        #expect(report.activity.map(\.what) == ["Scan", "Clean", "Verify startup disk"])
        #expect(report.activity.map(\.result) == ["183.3 GB safe to clear", "41.6 GB cleared, 388 items", "No errors"])

        #expect(report.snapshots?.count == 3)
        #expect(report.snapshots?.bytes == 21_500_000_000)
        #expect(MaintenanceReport.summaryText == "that macOS will not run for you. None is needed often; each says when it helps.")
        #expect(MaintenanceReport.footnote == "Sauber leaves out tasks that no longer do anything on current macOS, such as periodic scripts and cache rebuilds.")
    }

    @Test func everyRowShowsTheCommandItRuns() {
        let commands = Dictionary(uniqueKeysWithValues: MaintenanceReport.demo().tasks.map { ($0.id, $0.command) })
        #expect(commands[.thinSnapshots] == "tmutil thinlocalsnapshots / 999999999999999 4")
        #expect(commands[.flushDNS] == "dscacheutil -flushcache\nkillall -HUP mDNSResponder")
        #expect(commands[.reindexSpotlight] == "mdutil -E /")
        #expect(commands[.resetPermissions] == "diskutil resetUserPermissions / 501")
        #expect(commands[.verifyDisk] == "diskutil verifyVolume /")
        #expect(commands[.resetQuickLook] == "qlmanage -r cache\nqlmanage -r")
    }

    @Test func theReportSurvivesBeingSaved() throws {
        let report = MaintenanceReport.demo()
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let copy = try decoder.decode(MaintenanceReport.self, from: encoder.encode(report))
        #expect(copy.tasks == report.tasks)
        #expect(copy.activity == report.activity)
        #expect(copy.snapshots == report.snapshots)
        #expect(copy.helper == report.helper)
    }

    @Test func theSnapshotSentenceFollowsWhatIsKnown() {
        func text(_ snapshots: LocalSnapshots?) -> String {
            MaintenanceText.text(.thinSnapshots, snapshots: snapshots, volumeName: "Macintosh HD", units: .decimal)
        }
        #expect(text(nil).hasPrefix("Local Time Machine snapshots hold space"))
        #expect(text(LocalSnapshots(names: [], bytes: 0)).hasPrefix("No local Time Machine snapshots right now."))
        // A real figure is an estimate and says so; the sample figure is exact.
        #expect(text(LocalSnapshots(names: ["a", "b"], bytes: 4_200_000_000))
            == "2 Time Machine snapshots hold up to 4.2 GB. macOS drops them within a day; this returns the space now.")
        #expect(text(LocalSnapshots(names: ["a"], bytes: 4_200_000_000))
            == "1 Time Machine snapshot holds up to 4.2 GB. macOS drops it within a day; this returns the space now.")
        #expect(text(LocalSnapshots(names: ["a", "b"], bytes: 0))
            == "2 Time Machine snapshots hold space. macOS drops them within a day; this returns the space now.")
    }

    @Test func theNoteBesideTheButtonFollowsTheLastRun() {
        let now = Date()
        func run(_ daysAgo: Double, _ result: String = "Done", ok: Bool = true) -> MaintenanceRun {
            MaintenanceRun(date: now.addingTimeInterval(-daysAgo * 86_400), result: result, ok: ok)
        }
        #expect(MaintenanceText.meta(.flushDNS, lastRun: nil, now: now) == "Never run")
        #expect(MaintenanceText.meta(.flushDNS, lastRun: run(0), now: now) == "Last run just now")
        #expect(MaintenanceText.meta(.flushDNS, lastRun: run(3), now: now) == "Last run 3 days ago")
        #expect(MaintenanceText.meta(.reindexSpotlight, lastRun: run(125), now: now) == "Last run 4 months ago")
        #expect(MaintenanceText.meta(.verifyDisk, lastRun: run(62, "No errors"), now: now) == "No errors, 2 months ago")
        #expect(MaintenanceText.meta(.verifyDisk, lastRun: run(1, "Failed: disk5 is damaged", ok: false), now: now) == "Failed 1 day ago")
        #expect(MaintenanceText.meta(.flushDNS, lastRun: run(800), now: now) == "Last run 2 years ago")
    }

    @Test func snapshotsWithoutAFigureStillMarkTheRow() {
        let now = Date()
        let task = MaintenanceText.task(
            .thinSnapshots, snapshots: LocalSnapshots(names: ["a", "b"], bytes: 0), lastRun: nil,
            volumeName: "Macintosh HD", units: .decimal, now: now, userID: 501)
        #expect(task.meta == "2 snapshots")
        #expect(task.highlighted)

        let none = MaintenanceText.task(
            .thinSnapshots, snapshots: LocalSnapshots(names: [], bytes: 0), lastRun: nil,
            volumeName: "Macintosh HD", units: .decimal, now: now, userID: 501)
        #expect(none.meta == "Never run")
        #expect(!none.highlighted)
    }

    @Test func notingARunChangesOnlyTheModel() {
        var report = MaintenanceReport.demo()
        let now = Date()
        report.note(MaintenanceRunner.sample(.thinSnapshots), for: .thinSnapshots, at: now, userID: 501)

        let thin = report.task(.thinSnapshots)
        #expect(thin?.meta == "Last run just now")
        #expect(thin?.highlighted == false)
        #expect(thin?.text.hasPrefix("No local Time Machine snapshots right now.") == true)
        #expect(report.snapshots?.count == 0)
        #expect(report.activity.count == 4)
        #expect(report.activity.first?.what == "Thin local snapshots")
        #expect(report.activity.first?.result == "21.5 GB returned")
        #expect(report.activity.first?.when == nil)
        // The other rows are as they were.
        #expect(report.task(.verifyDisk)?.meta == "No errors, 2 months ago")

        report.note(MaintenanceOutcome(ok: false, result: "Failed: no"), for: .flushDNS, at: now)
        #expect(report.task(.flushDNS)?.meta == "Failed just now")
    }

    @Test func onlyQuickLookRunsWithoutTheHelper() {
        #expect(MaintenanceTaskID.allCases.filter { !$0.needsHelper } == [.resetQuickLook])
        #expect(MaintenanceTaskID.resetQuickLook.helperTask(userID: 501) == nil)
        #expect(MaintenanceTaskID.thinSnapshots.helperTask(userID: 501) == .thinLocalSnapshots)
        #expect(MaintenanceTaskID.flushDNS.helperTask(userID: 501) == .flushDNSCache)
        #expect(MaintenanceTaskID.reindexSpotlight.helperTask(userID: 501) == .reindexSpotlight)
        #expect(MaintenanceTaskID.resetPermissions.helperTask(userID: 501) == .resetHomePermissions(uid: 501))
        #expect(MaintenanceTaskID.verifyDisk.helperTask(userID: 501) == .verifyStartupDisk)
    }

    @Test func theSlowTasksAskFirst() {
        #expect(MaintenanceTaskID.allCases.filter { $0.confirmation != nil } == [.reindexSpotlight, .resetPermissions, .verifyDisk])
    }
}

@Suite struct MaintenanceHistoryTests {
    @Test func theHistoryIsKeptBetweenRuns() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let context = AppContext.fixture(home: fx.home, root: fx.root)
        #expect(MaintenanceHistory.load(context) == MaintenanceHistory())

        var history = MaintenanceHistory()
        // Whole seconds: the file keeps dates to the second.
        let date = Date(timeIntervalSince1970: 1_780_000_000)
        history[.verifyDisk] = MaintenanceRun(date: date, result: "No errors", ok: true)
        history.save(context)

        #expect(FSScan.exists(MaintenanceHistory.file(context)))
        #expect(MaintenanceHistory.load(context)[.verifyDisk] == MaintenanceRun(date: date, result: "No errors", ok: true))
        #expect(MaintenanceHistory.load(context)[.flushDNS] == nil)
    }

    @Test func theDemoNeitherReadsNorWritesIt() {
        let context = AppContext.demo()
        var history = MaintenanceHistory()
        history[.flushDNS] = MaintenanceRun(date: Date(), result: "Flushed", ok: true)
        history.save(context)
        #expect(!FSScan.exists(MaintenanceHistory.file(context)))
        #expect(MaintenanceHistory.load(context) == MaintenanceHistory())
    }

    @Test func theLaterOfLogAndHistoryCounts() {
        let now = Date()
        var history = MaintenanceHistory()
        history[.flushDNS] = MaintenanceRun(date: now.addingTimeInterval(-100), result: "Flushed", ok: true)
        history[.verifyDisk] = MaintenanceRun(date: now.addingTimeInterval(-100), result: "No errors", ok: true)
        let entries = [
            ActivityEntry(date: now.addingTimeInterval(-50), kind: .maintenance, title: "Flush DNS cache", result: "Failed: no"),
            ActivityEntry(date: now.addingTimeInterval(-900), kind: .maintenance, title: "Flush DNS cache", result: "Flushed"),
            ActivityEntry(date: now.addingTimeInterval(-500), kind: .maintenance, title: "Verify startup disk", result: "Failed: old"),
            ActivityEntry(date: now.addingTimeInterval(-10), kind: .maintenance, title: "Reindex Spotlight", result: "Rebuilding started"),
            // A clean with the same title is not a maintenance run.
            ActivityEntry(date: now, kind: .clean, title: "Reset Quick Look cache", result: "1 MB cleared, 1 items"),
        ]
        let merged = history.merged(with: entries)
        #expect(merged[.flushDNS] == MaintenanceRun(date: now.addingTimeInterval(-50), result: "Failed: no", ok: false))
        #expect(merged[.verifyDisk]?.result == "No errors")
        #expect(merged[.reindexSpotlight]?.ok == true)
        #expect(merged[.resetQuickLook] == nil)
        #expect(merged[.thinSnapshots] == nil)
    }
}
