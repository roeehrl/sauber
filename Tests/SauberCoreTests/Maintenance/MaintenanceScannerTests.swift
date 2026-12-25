import Foundation
import Testing
@testable import SauberCore

@Suite struct MaintenanceScannerTests {
    @Test func theDemoScanIsTheSampleData() async {
        let report = await MaintenanceScanner(context: .demo()).scan()
        let sample = MaintenanceReport.demo()
        #expect(report.tasks.map(\.text) == sample.tasks.map(\.text))
        #expect(report.tasks.map(\.meta) == sample.tasks.map(\.meta))
        #expect(report.activity.map(\.result) == sample.activity.map(\.result))
        #expect(report.helper == .installed)
    }

    @Test func aMacWithoutTheHelperStillListsTheSixTasks() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let context = AppContext.fixture(home: fx.home, root: fx.root)
        let report = await MaintenanceScanner(context: context).scan()

        #expect(report.tasks.map(\.id) == MaintenanceTaskID.allCases)
        #expect(report.tasks.allSatisfy { $0.meta == "Never run" })
        #expect(report.tasks.allSatisfy { !$0.highlighted })
        #expect(report.helper == .unavailable)
        #expect(report.snapshots == nil)
        #expect(report.task(.thinSnapshots)?.text.hasPrefix("Local Time Machine snapshots hold space") == true)
        #expect(report.activity.isEmpty)
        #expect(report.headline == "6 tasks")
        #expect(report.totals.items == 6)
        #expect(report.totals.foundBytes == 0)
        #expect(!report.scheduleInstalled)
    }

    @Test func scanningWritesNothing() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let context = AppContext.fixture(home: fx.home, root: fx.root)
        _ = await MaintenanceScanner(context: context).scan()
        #expect(FSScan.children(fx.home).isEmpty)
        #expect(FSScan.children(fx.root).map(\.lastPathComponent) == ["Users"])
    }

    @Test func withoutTheHelperSnapshotsAreListedDirectly() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.tool("/usr/bin/tmutil", body: """
            echo "Snapshots for volume group containing disk /:"
            echo "com.apple.os.update-MSUPrepareUpdate"
            echo "com.apple.TimeMachine.2026-12-25-061502.local"
            echo "com.apple.TimeMachine.2026-12-25-071448.local"
            """)
        let context = AppContext.fixture(home: fx.home, root: fx.root)
        let report = await MaintenanceScanner(context: context).scan()

        #expect(report.snapshots?.names == ["com.apple.TimeMachine.2026-12-25-061502.local", "com.apple.TimeMachine.2026-12-25-071448.local"])
        #expect(fx.calls("tmutil") == ["listlocalsnapshots /"])
        let thin = try #require(report.task(.thinSnapshots))
        #expect(thin.highlighted)
        #expect(thin.meta == "2 snapshots")
        #expect(thin.text == "2 Time Machine snapshots hold space. macOS drops them within a day; this returns the space now.")
    }

    @Test func withTheHelperItsFiguresAreShown() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let helper = MaintenanceFakeHelper { task in
            #expect(task == .listLocalSnapshots)
            return HelperReply(
                ok: true,
                output: "com.apple.TimeMachine.a.local\ncom.apple.TimeMachine.b.local\ncom.apple.TimeMachine.c.local",
                bytes: 21_500_000_000)
        }
        let report = await MaintenanceScanner(context: fx.context(helper: helper)).scan()

        #expect(report.helper == .installed)
        #expect(report.snapshots?.count == 3)
        #expect(await helper.asked == [.listLocalSnapshots])
        let thin = try #require(report.task(.thinSnapshots))
        #expect(thin.meta == "Frees up to 21.5 GB")
        #expect(thin.highlighted)
        #expect(thin.text == "3 Time Machine snapshots hold up to 21.5 GB. macOS drops them within a day; this returns the space now.")
    }

    @Test func aHelperThatFailsLeavesTheSnapshotsUnknown() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let helper = MaintenanceFakeHelper { _ in throw HelperError.failed("The helper tool did not answer") }
        let report = await MaintenanceScanner(context: fx.context(helper: helper)).scan()
        #expect(report.snapshots == nil)
        #expect(report.task(.thinSnapshots)?.highlighted == false)
        #expect(report.task(.thinSnapshots)?.meta == "Never run")
    }

    @Test func aHelperThatIsNotInstalledIsNotAsked() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        for status in [HelperStatus.notInstalled, .needsApproval] {
            let helper = MaintenanceFakeHelper(status: status)
            let report = await MaintenanceScanner(context: fx.context(helper: helper)).scan()
            #expect(report.helper == status)
            #expect(await helper.asked.isEmpty)
        }
    }

    @Test func theLastRunComesFromTheLog() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let context = AppContext.fixture(home: fx.home, root: fx.root)
        let now = context.env.now()
        await context.log.record(ActivityEntry(
            date: now.addingTimeInterval(-3 * 86_400 - 60), kind: .maintenance, title: "Verify startup disk", result: "No errors"))
        await context.log.record(ActivityEntry(
            date: now.addingTimeInterval(-2 * 3600 - 60), kind: .maintenance, title: "Flush DNS cache", result: "Flushed"))
        await context.log.record(ActivityEntry(
            date: now.addingTimeInterval(-600), kind: .scan, title: "Scan", result: "183.3 GB safe to clear"))

        let report = await MaintenanceScanner(context: context).scan()
        #expect(report.task(.verifyDisk)?.meta == "No errors, 3 days ago")
        #expect(report.task(.flushDNS)?.meta == "Last run 2 hours ago")
        #expect(report.task(.reindexSpotlight)?.meta == "Never run")
        #expect(report.activity.map(\.what) == ["Scan", "Flush DNS cache", "Verify startup disk"])
        #expect(report.activity.map(\.result) == ["183.3 GB safe to clear", "Flushed", "No errors"])
        #expect(report.activity.allSatisfy { $0.when == nil })
    }

    @Test func aRunOlderThanTheLogIsRememberedByTheHistory() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let context = AppContext.fixture(home: fx.home, root: fx.root)
        var history = MaintenanceHistory()
        history[.reindexSpotlight] = MaintenanceRun(
            date: context.env.now().addingTimeInterval(-125 * 86_400), result: "Rebuilding started", ok: true)
        history.save(context)

        let report = await MaintenanceScanner(context: context).scan()
        #expect(report.task(.reindexSpotlight)?.meta == "Last run 4 months ago")
        #expect(report.activity.isEmpty)
    }

    @Test func recentActivityIsNewestFirstWithoutTheEnginesTwin() {
        let now = Date()
        var entries = [
            ActivityEntry(date: now.addingTimeInterval(-30), kind: .clean, title: MaintenanceReport.quickLookEngineTitle, result: "12 MB cleared, 2 items"),
            ActivityEntry(date: now.addingTimeInterval(-29), kind: .maintenance, title: "Reset Quick Look cache", result: "Reset"),
            ActivityEntry(date: now.addingTimeInterval(-5_000), kind: .clean, title: "Clean", result: "41.6 GB cleared, 388 items"),
            ActivityEntry(date: now.addingTimeInterval(-10), kind: .update, title: "Update", result: "1.5.0 installed"),
        ]
        #expect(MaintenanceScanner.activity(from: entries).map(\.what) == ["Update", "Reset Quick Look cache", "Clean"])

        for i in 0..<40 {
            entries.append(ActivityEntry(date: now.addingTimeInterval(-10_000 - Double(i)), kind: .scan, title: "Scan", result: "\(i)"))
        }
        let lines = MaintenanceScanner.activity(from: entries)
        #expect(lines.count == MaintenanceReport.activityLimit)
        #expect(lines.first?.what == "Update")
    }

    @Test func theScheduleIsReportedAsItIs() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.tool("/Applications/Sauber.app/Contents/MacOS/Sauber")
        var settings = SauberSettings()
        settings.weeklyScan = true
        try ScheduleInstaller(env: fx.env, appBundle: fx.url("/Applications/Sauber.app"), userID: 501, launchctl: nil).apply(settings)

        let report = await MaintenanceScanner(context: AppContext.fixture(home: fx.home, root: fx.root)).scan()
        #expect(report.scheduleInstalled)
    }

    /// The app puts the launch agent right when this and the setting disagree.
    @Test func anAgentOfAnEarlierVersionIsNeverReportedAsRight() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let command = try fx.tool("/Applications/Sauber.app/Contents/Resources/bin/sauber")
        let old: [String: Any] = ["Label": AppInfo.scheduleLabel, "ProgramArguments": [command.path, "scan", "--scheduled"]]
        let context = AppContext.fixture(home: fx.home, root: fx.root)
        let file = MaintenanceScanner(context: context).schedule.plistURL
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: old, format: .xml, options: 0).write(to: file)

        // Switched off, it is still there and must go; switched on, it must be written again.
        #expect(await MaintenanceScanner(context: context).scan().scheduleInstalled)
        context.settings.update { $0.weeklyScan = true }
        #expect(await !MaintenanceScanner(context: context).scan().scheduleInstalled)
    }

    @Test func theSettingsReachTheReport() async throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let context = AppContext.fixture(home: fx.home, root: fx.root)
        context.settings.update {
            $0.logRetentionDays = 90
            $0.units = .binary
        }
        let report = await MaintenanceScanner(context: context).scan()
        #expect(report.logRetentionDays == 90)
        #expect(report.units == .binary)
    }
}
