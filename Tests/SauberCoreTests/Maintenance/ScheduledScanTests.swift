import Foundation
import Testing
@testable import SauberCore

@Suite struct ScheduledScanTests {
    /// A stand-in Sauber.app with the `sauber` command inside it.
    private func makeApp(in fx: MaintenanceFixture) throws -> URL {
        try fx.tool("/Applications/Sauber.app/Contents/Resources/bin/sauber")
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
        let program = app.appendingPathComponent("Contents/Resources/bin/sauber")
        let plist = makeInstaller(fx, app: app).propertyList(weekly(weekday: 4, hour: 7), program: program)

        #expect(plist["Label"] as? String == AppInfo.scheduleLabel)
        #expect(plist["ProgramArguments"] as? [String] == [program.path, "scan", "--scheduled"])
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
        #expect((plist["ProgramArguments"] as? [String])?.last == "--scheduled")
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

    @Test func anAppWithoutTheCommandIsAnError() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let bare = try fx.folder("/Applications/Sauber.app/Contents")
        let installer = makeInstaller(fx, app: bare.deletingLastPathComponent())
        let command = fx.url("/Applications/Sauber.app/Contents/Resources/bin/sauber").path
        #expect(throws: ScheduleError.commandMissing(command)) { try installer.apply(weekly()) }
        #expect(!FSScan.exists(installer.plistURL))
    }

    @Test func anAppThatMacOSRunsFromATemporaryPlaceIsNotScheduled() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.tool("/private/var/folders/xx/T/AppTranslocation/1234-ABCD/d/Sauber.app/Contents/Resources/bin/sauber")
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
        #expect((try installed(fx)["ProgramArguments"] as? [String])?.first == moved.path + "/Contents/Resources/bin/sauber")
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
