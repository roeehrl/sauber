import Foundation
import Synchronization
import Testing
@testable import SauberCore

/// How many blocked tasks have started, and how many were not let go in time.
private final class Counts: Sendable {
    let started = Atomic(0)
    let gaveUp = Atomic(0)
}

@Suite struct ScheduledScanTests {
    /// A stand-in Sauber.app with its program inside it.
    private func makeApp(in fx: MaintenanceFixture) throws -> URL {
        try fx.tool("/Applications/Sauber.app/Contents/MacOS/Sauber")
        return fx.url("/Applications/Sauber.app")
    }

    /// An installer that writes into the stand-in home folder and never talks to launchd.
    private func makeInstaller(_ fx: MaintenanceFixture, app: URL?) -> ScheduleInstaller {
        ScheduleInstaller(env: fx.env, appBundle: app, userID: 501, launchctl: nil)
    }

    private func weekly(weekday: Int = 1, hour: Int = 10) -> SauberSettings {
        var settings = SauberSettings()
        settings.weeklyScan = true
        settings.scheduleWeekday = weekday
        settings.scheduleHour = hour
        return settings
    }

    private func installed(_ fx: MaintenanceFixture) throws -> [String: Any] {
        let data = try Data(contentsOf: fx.url("/Users/tester/Library/LaunchAgents/\(AppInfo.scheduleLabel).plist"))
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test func theScheduleReadsAsWords() {
        #expect(ScheduledScan.summary(SauberSettings()) == "Sundays at 10:00")
        #expect(ScheduledScan.summary(weekly(weekday: 4, hour: 7)) == "Wednesdays at 07:00")
        #expect(ScheduledScan.summary(weekly(weekday: 7, hour: 23)) == "Saturdays at 23:00")
        // Values outside the calendar are pulled back into it.
        #expect(ScheduledScan.summary(weekly(weekday: 0, hour: 99)) == "Sundays at 23:00")
        #expect(ScheduledScan.summary(weekly(weekday: 12, hour: -3)) == "Saturdays at 00:00")
    }

    @Test func theLaunchAgentRunsTheScanOnceAWeek() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let app = try makeApp(in: fx)
        let program = app.appendingPathComponent("Contents/MacOS/Sauber")
        let plist = makeInstaller(fx, app: app).propertyList(weekly(weekday: 4, hour: 7), program: program)

        #expect(plist["Label"] as? String == AppInfo.scheduleLabel)
        #expect(plist["ProgramArguments"] as? [String] == [program.path, "--scheduled-scan"])
        // launchd counts Sunday as 0; the settings count it as 1.
        #expect(plist["StartCalendarInterval"] as? [String: Int] == ["Weekday": 3, "Hour": 7, "Minute": 0])
        #expect(plist["RunAtLoad"] as? Bool == false)
        #expect(plist["AssociatedBundleIdentifiers"] as? [String] == [AppInfo.bundleID])
        #expect(ScheduleInstaller.launchdWeekday(SauberSettings()) == 0)
    }

    @Test func turningTheWeeklyScanOnWritesTheLaunchAgent() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let installer = makeInstaller(fx, app: try makeApp(in: fx))
        #expect(!installer.isInstalled)

        try installer.apply(weekly())
        #expect(installer.isInstalled)
        let plist = try installed(fx)
        #expect(plist["Label"] as? String == AppInfo.scheduleLabel)
        #expect((plist["ProgramArguments"] as? [String])?.last == "--scheduled-scan")
        #expect((plist["StartCalendarInterval"] as? [String: Int])?["Hour"] == 10)

        // Changing the hour rewrites it.
        try installer.apply(weekly(weekday: 2, hour: 18))
        let changed = try installed(fx)
        #expect(changed["StartCalendarInterval"] as? [String: Int] == ["Weekday": 1, "Hour": 18, "Minute": 0])
    }

    @Test func theLaunchAgentIsNotWritableByOthers() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let installer = makeInstaller(fx, app: try makeApp(in: fx))
        try installer.apply(weekly())
        let attributes = try FileManager.default.attributesOfItem(atPath: installer.plistURL.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o644)
    }

    @Test func turningTheWeeklyScanOffRemovesTheLaunchAgent() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let installer = makeInstaller(fx, app: try makeApp(in: fx))
        try fx.file("/Users/tester/Library/LaunchAgents/com.vendor.other.plist")
        try installer.apply(weekly())
        #expect(FSScan.exists(installer.plistURL))

        try installer.apply(SauberSettings())
        #expect(!FSScan.exists(installer.plistURL))
        #expect(!installer.isInstalled)
        // Other people's launch agents are not Sauber's to touch.
        #expect(fx.exists("/Users/tester/Library/LaunchAgents/com.vendor.other.plist"))
        // Turning it off twice is fine.
        try installer.apply(SauberSettings())
    }

    @Test func outsideTheAppNothingIsChangedAndTheErrorSaysSo() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let installer = makeInstaller(fx, app: nil)
        #expect(throws: ScheduleError.notInAppBundle) { try installer.apply(weekly()) }
        #expect(!FSScan.exists(installer.plistURL))
        #expect(!installer.isInstalled)
        // Nothing to do and nothing installed: no error either.
        try installer.apply(SauberSettings())

        // A schedule left by the real app is not removed from outside it.
        try fx.file("/Users/tester/Library/LaunchAgents/\(AppInfo.scheduleLabel).plist")
        #expect(throws: ScheduleError.notInAppBundle) { try installer.apply(SauberSettings()) }
        #expect(FSScan.exists(installer.plistURL))
    }

    @Test func anAppWithoutItsProgramIsAnError() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let bare = try fx.folder("/Applications/Sauber.app/Contents")
        let installer = makeInstaller(fx, app: bare.deletingLastPathComponent())
        let command = fx.url("/Applications/Sauber.app/Contents/MacOS/Sauber").path
        #expect(throws: ScheduleError.commandMissing(command)) { try installer.apply(weekly()) }
        #expect(!FSScan.exists(installer.plistURL))
    }

    @Test func anAppThatMacOSRunsFromATemporaryPlaceIsNotScheduled() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.tool("/private/var/folders/xx/T/AppTranslocation/1234-ABCD/d/Sauber.app/Contents/MacOS/Sauber")
        let app = fx.url("/private/var/folders/xx/T/AppTranslocation/1234-ABCD/d/Sauber.app")
        let installer = makeInstaller(fx, app: app)
        #expect(throws: ScheduleError.appWillMove) { try installer.apply(weekly()) }
        #expect(!FSScan.exists(installer.plistURL))
        // Turning the schedule off still works from there.
        try installer.apply(SauberSettings())
    }

    @Test func theRealScheduleIsOutOfReachOfATestRun() throws {
        // The test runner sits inside some other app, or none: never Sauber.app.
        #expect(ScheduleInstaller.live().appBundle == nil)
    }

    @Test func aFileThatIsNotSaubersLaunchAgentDoesNotCountAsInstalled() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let installer = makeInstaller(fx, app: try makeApp(in: fx))
        try fx.file("/Users/tester/Library/LaunchAgents/\(AppInfo.scheduleLabel).plist")
        #expect(!installer.isInstalled)
    }

    @Test func aScheduleWhoseAppIsGoneDoesNotCountAsInstalled() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let old = makeInstaller(fx, app: try makeApp(in: fx))
        try old.apply(weekly())
        #expect(old.isInstalled)

        // The app moves: the launch agent points at nothing until it is written again.
        let moved = try fx.folder("/Users/tester/Applications").appendingPathComponent("Sauber.app")
        try FileManager.default.moveItem(at: fx.url("/Applications/Sauber.app"), to: moved)
        let new = makeInstaller(fx, app: moved)
        #expect(!new.isInstalled)
        try new.apply(weekly())
        #expect(new.isInstalled)
        #expect((try installed(fx)["ProgramArguments"] as? [String])?.first == moved.path + "/Contents/MacOS/Sauber")
    }

    @Test func anAgentOfAnEarlierVersionIsWrittenAgain() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let app = try makeApp(in: fx)
        // Earlier versions had launchd start the command inside the app.
        let command = try fx.tool("/Applications/Sauber.app/Contents/Resources/bin/sauber")
        let installer = makeInstaller(fx, app: app)
        var old = installer.propertyList(weekly(), program: command)
        old["ProgramArguments"] = [command.path, "scan", "--scheduled"]
        try fx.folder("/Users/tester/Library/LaunchAgents")
        try PropertyListSerialization.data(fromPropertyList: old, format: .xml, options: 0).write(to: installer.plistURL)

        // It does not count, which is what makes the app put it right.
        #expect(!installer.isInstalled)
        try installer.apply(weekly())
        #expect(installer.isInstalled)
        #expect(try installed(fx)["ProgramArguments"] as? [String] == [
            app.path + "/Contents/MacOS/Sauber", ScheduledScan.option,
        ])
    }

    @Test func theScanIsTheOneTheCommandKnows() throws {
        #expect(try CLIParser.parse(ScheduledScan.command) == .scan(json: false, scheduled: true))
    }

    @Test func switchingItOnAsksForNotifications() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let asked = Mutex(0)
        var installer = makeInstaller(fx, app: try makeApp(in: fx))
        installer.askForNotifications = { asked.withLock { $0 += 1 } }
        try installer.apply(SauberSettings())
        #expect(asked.withLock { $0 } == 0)
        try installer.apply(weekly())
        #expect(asked.withLock { $0 } == 1)

        // Not when it could not be switched on.
        installer.appBundle = nil
        #expect(throws: ScheduleError.notInAppBundle) { try installer.apply(weekly()) }
        #expect(asked.withLock { $0 } == 1)
    }

    /// Takes up a thread until `gate` opens. Returns false if it never did.
    private static func hold(_ gate: DispatchSemaphore) -> Bool {
        gate.wait(timeout: .now() + 30) == .success
    }

    @Test func switchingItOffNeedsNoneOfTheSharedThreads() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let installer = makeInstaller(fx, app: try makeApp(in: fx))
        try installer.apply(weekly())

        // Every thread that Swift runs asynchronous work on is taken. There are as many as
        // the Mac has cores, and this test is on one of them.
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let gate = DispatchSemaphore(value: 0)
        let counts = Counts()
        for _ in 0..<cores {
            Task.detached(priority: .high) {
                counts.started.add(1, ordering: .relaxed)
                if !Self.hold(gate) { counts.gaveUp.add(1, ordering: .relaxed) }
            }
        }
        let limit = Date().addingTimeInterval(5)
        while counts.started.load(ordering: .relaxed) < cores - 1, Date() < limit { Thread.sleep(forTimeInterval: 0.01) }

        try installer.apply(SauberSettings())
        #expect(counts.gaveUp.load(ordering: .relaxed) == 0, "the schedule was only removed once the threads were free again")
        for _ in 0..<cores { gate.signal() }
        #expect(!FSScan.exists(installer.plistURL))
    }

    @Test func theDemoNeverTouchesTheDisk() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        var env = fx.env
        env.isDemo = true
        let installer = ScheduleInstaller(env: env, appBundle: try makeApp(in: fx), userID: 501, launchctl: nil)
        try installer.apply(weekly())
        #expect(!FSScan.exists(installer.plistURL))
        #expect(!installer.isInstalled)
    }
}
