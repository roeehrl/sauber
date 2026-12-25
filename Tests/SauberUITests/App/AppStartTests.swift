import Foundation
import Synchronization
import Testing
@testable import SauberCore
@testable import SauberUI

/// A helper of the version before, which macOS does not take again.
private final class StuckHelper: PrivilegedHelper {
    private let current = Mutex(HelperStatus.installed)

    func status() async -> HelperStatus { current.withLock { $0 } }
    func version() async -> String? { "0.0.1" }
    func install() async throws { throw HelperError.failed("macOS said no") }
    func uninstall() async throws { current.withLock { $0 = .notInstalled } }
    func run(_ task: HelperTask) async throws -> HelperReply { throw HelperError.failed("not in this test") }
}

/// What the app picks up when it opens: where an update left it, and the weekly scan.
@MainActor @Suite struct AppStartTests {
    private func record(_ context: AppContext, daysAgo: Double = 3, cleaned: CleanSummary? = nil) throws -> ScheduledScanRecord {
        let date = context.env.now().addingTimeInterval(-daysAgo * 86_400)
        let found = SectionSummary(
            section: .developer, title: "Developer",
            totals: SectionTotals(foundBytes: 50_000_000_000, safeBytes: 41_000_000_000, reviewBytes: 9_000_000_000, items: 3),
            headline: "")
        let record = ScheduledScanRecord(
            result: ScanResult(date: date, seconds: 30, volume: .demo, sections: [found]), cleaned: cleaned)
        try record.write(context)
        return record
    }

    @Test func anUpdateReopensWhereItWasAndScansAgain() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        let before = makeApp(context)
        before.startScan()
        #expect(await becomes { before.phase == .results })
        before.selection = .largeFiles
        before.updates.reopen(as: "9.9.9")
        #expect(ReopenState.file(context).written != nil)

        let after = makeApp(context)
        #expect(after.selection == .overview)
        await after.start()
        #expect(after.selection == .largeFiles)
        #expect(await becomes { after.phase == .results })
        // It is told once: the next start is an ordinary one.
        #expect(ReopenState.file(context).written == nil)
        let later = makeApp(context)
        await later.start()
        #expect(later.selection == .overview)
        #expect(later.phase == .ready)
    }

    @Test func withoutAScanTheUpdateOnlyRestoresTheSection() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        ReopenState(section: .duplicates, hadScan: false).write(context)
        let app = makeApp(context)
        await app.start()
        #expect(app.selection == .duplicates)
        #expect(app.phase == .ready)
    }

    @Test func theWeeklyScanIsShownAndLookedAtAgain() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        _ = try record(context)
        let app = makeApp(context)
        app.noteScheduledScan()
        #expect(app.phase == .scanning)
        let note = try #require(app.scheduledScanNote)
        #expect(note.hasPrefix("Weekly scan, "))
        #expect(note.hasSuffix("41.0 GB was safe to clear."))

        // Stopped by the user: the line stays and the scan does not start by itself again.
        app.stopScan()
        app.noteScheduledScan()
        #expect(app.phase == .ready)
        #expect(app.scheduledScanNote != nil)

        app.startScan()
        #expect(await becomes { app.phase == .results })
        #expect(app.scheduledScanNote == nil)
        // The app has scanned since, so the next launch has nothing to tell.
        let next = makeApp(context)
        next.noteScheduledScan()
        #expect(next.phase == .ready)
        #expect(next.scheduledScanNote == nil)
    }

    @Test func startingTheAppReadsTheWeeklyScan() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        _ = try record(context)
        let app = makeApp(context)
        await app.start()
        #expect(app.phase != .ready)
        #expect(await becomes { app.phase == .results })
    }

    @Test func comingBackToTheAppReadsTheWeeklyScan() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        let app = makeApp(context)
        await app.start()
        app.becameActive()
        #expect(app.phase == .ready)
        // The scan runs while the app sits in the menu bar.
        _ = try record(context)
        app.becameActive()
        #expect(app.scheduledScanNote != nil)
        #expect(app.phase == .scanning)
        #expect(await becomes { app.phase == .results })
    }

    @Test func aListOnScreenIsNotReplaced() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        let app = makeApp(context)
        app.startScan()
        #expect(await becomes { app.phase == .results })
        _ = try record(context, daysAgo: -1)
        app.noteScheduledScan()
        #expect(app.phase == .results)
        #expect(app.scheduledScanNote != nil)
    }

    @Test func whatTheWeeklyCleanDidIsTold() throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        _ = try record(context, cleaned: CleanSummary(freedBytes: 12_000_000_000, removedItems: 40, outcomes: [
            CleanOutcome(id: "a", section: .developer, title: "Go", freedBytes: 12_000_000_000, removedItems: 40),
            CleanOutcome(id: "b", section: .developer, title: "npm", failures: ["~/.npm: not permitted"]),
        ]))
        let app = makeApp(context)
        app.noteScheduledScan()
        app.stopScan()
        #expect(app.scheduledScanNote?.hasSuffix(": 12.0 GB was cleared. npm could not be cleared: ~/.npm: not permitted.") == true)
    }

    @Test func theScanAfterAnUpdateWaitsForTheNewHelper() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let helper = FakeHelper(version: "0.0.1")
        let context = h.context(helper: helper)
        ReopenState(section: .developer, hadScan: true).write(context)
        let app = makeApp(context)
        await app.start()
        #expect(await becomes { app.phase == .results })
        #expect(helper.now.installs == 1)
        #expect(helper.now.tasks > 0)
        #expect(!helper.now.wasDisturbed)
        #expect(app.systemJunk.report?.items.contains { $0.source == .helper } == true)
    }

    @Test func aHelperThatIsSilentAfterAnUpdateIsRegisteredAgain() async throws {
        let h = try AppHome()
        defer { h.remove() }
        // On an ordinary start nothing is done about it.
        let silent = FakeHelper(version: nil)
        await makeApp(h.context(helper: silent)).start()
        #expect(silent.now.installs == 0)

        let context = h.context(helper: silent)
        let updater = Updater(context: context)
        updater.recordInstalled(InstalledUpdate(from: "0.0.1", to: updater.parts.currentVersion, date: Date()))
        ReopenState(section: .overview, hadScan: false).write(context)
        let app = makeApp(context)
        await app.start()
        #expect(silent.now.installs == 1)
        #expect(app.updates.helperCarriedOver == true)
    }

    @Test func aHelperThatWasLostInAnUpdateIsReported() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context(helper: StuckHelper())
        let updater = Updater(context: context)
        updater.recordInstalled(InstalledUpdate(from: "0.0.1", to: updater.parts.currentVersion, date: Date()))
        let app = makeApp(context)
        await app.start()
        #expect(app.updates.justUpdated != nil)
        #expect(app.updates.helperCarriedOver == false)
        #expect(app.maintenance.helperProblem != nil)
    }
}

/// The free space beside the icon in the menu bar, and the warning when it runs low.
@MainActor @Suite struct AppFreeSpaceTests {
    @Test func theFreeSpaceIsReadAgainFromTimeToTime() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        context.settings.update { $0.warnWhenSpaceIsLow = false; $0.menuBarShowsFreeSpace = true }
        let disk = FakeDisk(free: 90_000_000_000)
        let app = makeApp(context, disk: disk, watchInterval: .milliseconds(20))
        await app.start()
        // More than once: start-up itself looks too, and that is not what this is about.
        for free: Int64 in [10_000_000_000, 30_000_000_000, 20_000_000_000] {
            disk.free = free
            #expect(await becomes { app.volume.freeBytes == free })
        }
    }

    @Test func nothingIsReadWhenNobodyShowsIt() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        context.settings.update { $0.warnWhenSpaceIsLow = false; $0.menuBarShowsFreeSpace = false }
        let disk = FakeDisk(free: 90_000_000_000)
        let app = makeApp(context, disk: disk)
        let before = disk.reads
        await app.lookAtFreeSpace()
        #expect(disk.reads == before)
        app.settings.value.menuBarShowsFreeSpace = true
        await app.lookAtFreeSpace()
        #expect(disk.reads == before + 1)
    }

    @Test func aRemovalAnywhereIsFollowedByAnotherLook() async throws {
        let h = try AppHome()
        defer { h.remove() }
        try h.file(".Trash/old.zip", bytes: 40_000)
        let context = h.context()
        context.settings.update { $0.warnWhenSpaceIsLow = false }
        let disk = FakeDisk(free: 90_000_000_000)
        let app = makeApp(context, disk: disk)
        await app.start()
        // The first look of all has been had.
        #expect(await becomes { disk.reads >= 2 })
        disk.free = 130_000_000_000
        await app.stats.refreshTrash()
        await app.stats.emptyTrash()
        #expect(await becomes { app.volume.freeBytes == 130_000_000_000 })

        app.developer.setAllSelected(true)
        await app.systemJunk.scan()
        disk.free = 150_000_000_000
        await app.systemJunk.clean()
        #expect(await becomes { app.volume.freeBytes == 150_000_000_000 })
    }

    @Test func theWarningComesOnceUntilSpaceRecovers() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        #expect(context.settings.value.warnWhenSpaceIsLow)
        #expect(context.settings.value.lowSpaceBytes == 20_000_000_000)
        let notices = NoticeLog(), disk = FakeDisk(free: 25_000_000_000)
        func look(_ app: AppModel, free: Int64) async {
            disk.free = free
            await app.readVolume()
            await app.warnIfSpaceIsLow()?.value
        }
        let app = makeApp(context, notices: notices, disk: disk)
        await look(app, free: 25_000_000_000)
        #expect(notices.posted.isEmpty)
        await look(app, free: 19_000_000_000)
        #expect(notices.posted.map(\.title) == ["Test HD has 19.0 GB free"])
        // Lower still, a little above the level, and after a restart: the user knows.
        await look(app, free: 5_000_000_000)
        await look(app, free: 20_500_000_000)
        await look(app, free: 19_900_000_000)
        await look(makeApp(context, notices: notices, disk: disk), free: 4_000_000_000)
        #expect(notices.posted.count == 1)
        await look(app, free: 40_000_000_000)
        await look(app, free: 12_000_000_000)
        #expect(notices.posted.count == 2)
    }

    @Test func withTheWarningOffNothingIsSaid() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let context = h.context()
        context.settings.update { $0.warnWhenSpaceIsLow = false }
        let notices = NoticeLog()
        let app = makeApp(context, notices: notices, disk: FakeDisk(free: 1_000_000_000))
        await app.warnIfSpaceIsLow()?.value
        #expect(notices.posted.isEmpty)
    }

    @Test func permissionIsAskedWhenASwitchIsTurnedOnAndNotBefore() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let notices = NoticeLog()
        let app = makeApp(h.context(), notices: notices)
        await app.start()
        #expect(notices.asked == 0)
        let old = app.settings.value
        var new = old
        new.scheduleHour = 7
        app.notificationsMayBeNeeded(from: old, to: new)
        new.weeklyScan = true
        app.notificationsMayBeNeeded(from: old, to: new)
        #expect(await becomes { notices.asked == 1 })
        app.notificationsMayBeNeeded(from: new, to: old)
        try await Task.sleep(for: .milliseconds(50))
        #expect(notices.asked == 1)
    }

    @Test func aTestOrTheDemoHasNoNotificationCentre() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let notice = ScheduledNotice(title: "a", body: "b")
        #expect(await AppNotifier.standard(for: h.context()).post(notice) == false)
        #expect(await AppNotifier.standard(for: .demo()).post(notice) == false)
    }
}
