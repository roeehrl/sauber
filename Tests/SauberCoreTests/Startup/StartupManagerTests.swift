import Foundation
import Testing
@testable import SauberCore

@Suite struct StartupManagerTests {
    /// A user launch agent on the fixtures, as the scanner would report it.
    private func agent(_ fx: StartupFixture, _ label: String = "local.backup-sync", in folder: URL? = nil,
                       source: StartupSource = .userAgents) throws -> StartupItem {
        try fx.file("~/bin/backup-sync.sh", "#!/bin/zsh\ntrue\n")
        let file = try fx.plist(in: folder ?? fx.userAgents, label, [
            "ProgramArguments": ["/bin/zsh", "\(fx.home.path)/bin/backup-sync.sh"], "StartInterval": 1800,
        ])
        return StartupItem(
            id: StartupItem.makeID(.launchAgent, label), label: label, name: "backup-sync", vendor: "Unsigned shell script",
            kind: .launchAgent, source: source, path: file.path, displayPath: "~/Library/LaunchAgents/\(label).plist",
            signing: .unsigned, control: .launchctl, canRemove: source == .userAgents)
    }

    // MARK: - Off and on

    @Test func turnsAUserAgentOffWithLaunchctl() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx)
        let launchd = FakeLaunchd(guiJobs: ["local.backup-sync": (4242, nil)])
        let context = fx.context()
        let manager = StartupManager(context: context, system: fx.system(launchd))

        let outcome = await manager.setEnabled(item, false)
        #expect(outcome == .changed(isOn: false, note: nil))
        #expect(await launchd.changes == [
            ["disable", "gui/501/local.backup-sync"],
            ["bootout", "gui/501/local.backup-sync"],
        ])
        #expect(await launchd.guiDisabled["local.backup-sync"] == true)
        #expect(await !launchd.isLoaded("local.backup-sync"))
        // The file stays: turning off is not removing.
        let path = try #require(item.path)
        #expect(FSScan.exists(URL(fileURLWithPath: path)))
        // It is in the activity log.
        let entries = await context.log.entries()
        #expect(entries.first?.kind == .startup)
        #expect(entries.first?.title == "Turn off backup-sync")
    }

    @Test func turnsAUserAgentBackOn() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx)
        let launchd = FakeLaunchd(guiDisabled: ["local.backup-sync": true])
        let manager = StartupManager(context: fx.context(), system: fx.system(launchd))

        let path = try #require(item.path)
        let outcome = await manager.setEnabled(item, true)
        #expect(outcome == .changed(isOn: true, note: nil))
        #expect(await launchd.changes == [
            ["enable", "gui/501/local.backup-sync"],
            ["bootstrap", "gui/501", path],
        ])
        #expect(await launchd.isLoaded("local.backup-sync"))
    }

    @Test func saysSoWhenAJobKeepsRunningAfterBeingTurnedOff() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx)
        let launchd = FakeLaunchd(guiJobs: ["local.backup-sync": (4242, nil)], unstoppable: ["local.backup-sync"])
        let outcome = await StartupManager(context: fx.context(), system: fx.system(launchd)).setEnabled(item, false)
        #expect(outcome == .changed(isOn: false, note: "backup-sync is off from the next login. It is still running now."))
    }

    @Test func aSharedAgentIsTurnedOffForThisUserOnly() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx, "com.vendor.shared", in: fx.sharedAgents, source: .sharedAgents)
        let launchd = FakeLaunchd(guiJobs: ["com.vendor.shared": (1, nil)])
        let outcome = await StartupManager(context: fx.context(), system: fx.system(launchd)).setEnabled(item, false)
        #expect(outcome == .changed(isOn: false, note: nil))
        #expect(await launchd.changes.first == ["disable", "gui/501/com.vendor.shared"])
    }

    @Test func aSystemDaemonGoesThroughTheHelper() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let helper = FakeHelper()
        let launchd = FakeLaunchd()
        let daemon = StartupItem(
            id: "launchDaemon:com.northfield.seatplanner.helper", label: "com.northfield.seatplanner.helper",
            name: "Seat Planner Helper", vendor: "Northfield Software", kind: .launchDaemon, source: .daemons,
            path: fx.daemons.appendingPathComponent("com.northfield.seatplanner.helper.plist").path,
            signing: .developer(name: "Northfield Software", team: nil), control: .helper)
        let manager = StartupManager(context: fx.context(helper: helper), system: fx.system(launchd))

        #expect(await manager.setEnabled(daemon, false) == .changed(isOn: false, note: nil))
        #expect(await helper.tasks == [.setSystemDaemon(label: "com.northfield.seatplanner.helper", enabled: false)])
        // launchctl is never used for a daemon: it would need root.
        #expect(await launchd.calls.isEmpty)

        // Without the helper it fails and says what is missing.
        let without = await StartupManager(context: fx.context(), system: fx.system(launchd)).setEnabled(daemon, false)
        guard case .failed(let why) = without else {
            Issue.record("expected a failure, got \(without)")
            return
        }
        #expect(why.contains("helper tool"))
    }

    @Test func loginItemsAreLeftToSystemSettings() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let launchd = FakeLaunchd()
        let login = StartupItem(
            id: "loginItem:eu.exelban.Stats", label: "eu.exelban.Stats", name: "Stats", vendor: "Serhiy Mytrovtsiy",
            kind: .loginItem, source: .systemRecord, path: fx.place("/Applications/Stats.app").path, control: .systemSettings)
        let manager = StartupManager(context: fx.context(), system: fx.system(launchd))

        let outcome = await manager.setEnabled(login, false)
        guard case .needsSystemSettings(let what) = outcome else {
            Issue.record("expected System Settings, got \(outcome)")
            return
        }
        #expect(what.contains("look for Stats"))
        #expect(await launchd.calls.isEmpty)
        #expect(await manager.remove(login) == .refused("Sauber only removes launch agents in ~/Library/LaunchAgents."))
        #expect(!manager.canRemove(login))
    }

    // MARK: - What is never changed

    @Test func applesItemsAndSaubersOwnAreRefused() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let launchd = FakeLaunchd(guiJobs: ["com.apple.something": (1, nil), AppInfo.scheduleLabel: (2, nil)])
        let manager = StartupManager(context: fx.context(), system: fx.system(launchd))

        var apple = try agent(fx, "com.apple.something")
        apple.signing = .apple
        // Even if a caller claims the item can be changed, the label and signature decide.
        apple.control = .launchctl
        apple.canRemove = true
        #expect(await manager.setEnabled(apple, false) == .refused("Sauber leaves Apple's items alone."))
        #expect(await manager.remove(apple) == .refused("Sauber leaves Apple's items alone."))
        #expect(!manager.canRemove(apple))

        var own = try agent(fx, AppInfo.scheduleLabel)
        own.control = .launchctl
        own.canRemove = true
        #expect(await manager.setEnabled(own, false) == .refused("This belongs to Sauber. Change it in Sauber's settings."))
        #expect(await manager.remove(own) == .refused("This belongs to Sauber."))

        var helper = try agent(fx, AppInfo.helperLabel)
        helper.kind = .launchDaemon
        helper.control = .helper
        #expect(await manager.setEnabled(helper, false) == .refused("This belongs to Sauber. Change it in Sauber's settings."))

        #expect(await launchd.calls.isEmpty)
        let applePath = try #require(apple.path), ownPath = try #require(own.path)
        #expect(FSScan.exists(URL(fileURLWithPath: applePath)))
        #expect(FSScan.exists(URL(fileURLWithPath: ownPath)))
    }

    @Test func aLabelThatIsNotPlainNeverReachesLaunchctl() async throws {
        #expect(StartupManager.isPlainLabel("homebrew.mxcl.postgresql@17"))
        #expect(StartupManager.isPlainLabel("actions.runner.owner-repo.mac_1"))
        #expect(!StartupManager.isPlainLabel(""))
        #expect(!StartupManager.isPlainLabel("../system/com.apple.launchd"))
        #expect(!StartupManager.isPlainLabel("a b"))
        #expect(!StartupManager.isPlainLabel("-flag"))
        #expect(!StartupManager.isPlainLabel("label\nwith.newline"))

        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let launchd = FakeLaunchd()
        var item = try agent(fx)
        item.label = "x/../../system/com.example"
        let manager = StartupManager(context: fx.context(), system: fx.system(launchd))
        #expect(await manager.setEnabled(item, false) == .refused("Sauber does not hand this label to launchctl."))
        #expect(await manager.remove(item) == .refused("Sauber only removes launch agents in ~/Library/LaunchAgents."))
        #expect(await launchd.calls.isEmpty)
    }

    @Test func aFileThatChangedSinceTheScanIsLeftAlone() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        var item = try agent(fx)
        // The item claims a label the file on the disk does not have.
        item.label = "local.something-else"
        let launchd = FakeLaunchd(guiJobs: ["local.something-else": (1, nil)])
        let manager = StartupManager(context: fx.context(), system: fx.system(launchd))
        #expect(await manager.setEnabled(item, false) == .failed("backup-sync has changed since the scan. Scan again."))
        #expect(await manager.remove(item) == .failed("backup-sync has changed since the scan. Scan again."))
        #expect(await launchd.changes.isEmpty)
    }

    // MARK: - Removing

    @Test func removingStopsTheAgentAndMovesItsFileToTheTrash() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx)
        let file = URL(fileURLWithPath: try #require(item.path))
        let script = fx.place("~/bin/backup-sync.sh")
        let launchd = FakeLaunchd(guiJobs: ["local.backup-sync": (4242, nil)])
        let context = fx.context()
        let manager = StartupManager(context: context, system: fx.system(launchd))
        #expect(manager.canRemove(item))

        let outcome = await manager.remove(item)
        #expect(outcome == .removed)
        // Stopped first, then removed.
        #expect(await launchd.changes == [["bootout", "gui/501/local.backup-sync"]])
        #expect(await !launchd.isLoaded("local.backup-sync"))
        #expect(!FSScan.exists(file))
        // What it ran is not Sauber's to remove.
        #expect(FSScan.exists(script))

        // It went to the Trash through the engine, so it can be put back.
        let trashed = await context.journal.restorable()
        #expect(trashed.count == 1)
        #expect(trashed.first?.original == file.path)
        // The stand-in Trash, not the one of whoever runs the tests.
        #expect(FSScan.exists(fx.home.appendingPathComponent(".Trash/\(file.lastPathComponent)")))
        let entries = await context.log.entries()
        #expect(entries.first?.title == "Remove startup item")

        // And it can be put back.
        if let entry = trashed.first {
            try await context.journal.putBack(entry.id)
            #expect(FSScan.exists(file))
        }
    }

    @Test func nothingIsRemovedWhenTheAgentCannotBeStopped() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx)
        let file = URL(fileURLWithPath: try #require(item.path))
        let launchd = FakeLaunchd(guiJobs: ["local.backup-sync": (4242, nil)], unstoppable: ["local.backup-sync"])
        let context = fx.context()

        let outcome = await StartupManager(context: context, system: fx.system(launchd)).remove(item)
        #expect(outcome == .failed("backup-sync could not be stopped, so it was left in place."))
        #expect(FSScan.exists(file))
        #expect(await context.journal.restorable().isEmpty)
    }

    @Test func nothingIsRemovedWhenLaunchdCannotBeAsked() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx)
        let file = URL(fileURLWithPath: try #require(item.path))
        // No launchd at all: the state after "stop" cannot be checked, so fail closed.
        let outcome = await StartupManager(context: fx.context(), system: fx.system(nil)).remove(item)
        #expect(outcome == .failed("launchctl could not be started, so backup-sync was left in place."))
        #expect(FSScan.exists(file))

        let off = await StartupManager(context: fx.context(), system: fx.system(nil)).setEnabled(item, false)
        #expect(off == .failed("launchctl could not be started, so nothing was changed."))
    }

    @Test func aJobThatTakesAMomentToStopIsWaitedFor() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx)
        let launchd = FakeLaunchd(guiJobs: ["local.backup-sync": (4242, nil)], lingering: ["local.backup-sync": 3])
        #expect(await StartupManager(context: fx.context(), system: fx.system(launchd)).remove(item) == .removed)
    }

    @Test func aJobThatIsNotLoadedIsNotStoppedOrStarted() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx)
        let launchd = FakeLaunchd()
        let manager = StartupManager(context: fx.context(), system: fx.system(launchd))
        #expect(await manager.setEnabled(item, false) == .changed(isOn: false, note: nil))
        #expect(await launchd.changes == [["disable", "gui/501/local.backup-sync"]])
        #expect(await manager.remove(item) == .removed)
        #expect(await launchd.changes.count == 1)
    }

    @Test func aBorrowedLabelNeverStopsTheRealJob() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        // An unsigned script that calls itself Finder, while the real one is running.
        var item = try agent(fx, "com.apple.Finder")
        let launchd = FakeLaunchd(
            guiJobs: ["com.apple.Finder": (600, nil)],
            paths: ["com.apple.Finder": "/System/Library/LaunchAgents/com.apple.Finder.plist"])
        let context = fx.context()
        let manager = StartupManager(context: context, system: fx.system(launchd))
        guard case .refused = await manager.setEnabled(item, false) else {
            Issue.record("the real job would have been turned off")
            return
        }
        #expect(await launchd.changes.isEmpty)

        // The same while the real one is not loaded, whatever its file is called.
        let quiet = FakeLaunchd()
        try fx.plist(in: fx.place("/System/Library/LaunchAgents"), "Finder", ["Label": "com.apple.Finder", "Program": "/x"])
        guard case .refused = await StartupManager(context: context, system: fx.system(quiet)).setEnabled(item, false) else {
            Issue.record("the real job would have been turned off")
            return
        }
        #expect(await quiet.changes.isEmpty)

        // A daemon with a borrowed label is not handed to the helper either.
        try fx.plist(in: fx.place("/System/Library/LaunchDaemons"), "ssh", ["Label": "com.openssh.sshd", "Program": "/x"])
        var daemon = try agent(fx, "com.openssh.sshd", in: fx.daemons, source: .daemons)
        daemon.kind = .launchDaemon
        daemon.control = .helper
        let helper = FakeHelper()
        guard case .refused = await StartupManager(context: fx.context(helper: helper), system: fx.system(quiet)).setEnabled(daemon, false) else {
            Issue.record("the real daemon would have been turned off")
            return
        }
        #expect(await helper.tasks.isEmpty)

        // Its own file can go, and the real job keeps running.
        #expect(await manager.remove(item) == .removed)
        #expect(await launchd.changes.isEmpty)
        #expect(await launchd.isLoaded("com.apple.Finder"))
        item.signing = .missing
        #expect(StartupManager.isProtected(item))
    }

    @Test func aJobIsNotStoppedWhenItsFileIsExcluded() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx)
        let launchd = FakeLaunchd(guiJobs: ["local.backup-sync": (4242, nil)])
        let context = fx.context()
        context.settings.update { $0.exclusions = ["~/Library/LaunchAgents"] }
        let outcome = await StartupManager(context: context, system: fx.system(launchd)).remove(item)
        guard case .failed(let why) = outcome else {
            Issue.record("expected a failure, got \(outcome)")
            return
        }
        #expect(why.contains("excluded in Settings"))
        #expect(await launchd.changes.isEmpty)
        #expect(FSScan.exists(URL(fileURLWithPath: try #require(item.path))))
    }

    @Test func onlyAgentsInTheUsersOwnFolderAreRemoved() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let launchd = FakeLaunchd(guiJobs: ["com.vendor.shared": (1, nil), "local.elsewhere": (2, nil)])
        let manager = StartupManager(context: fx.context(), system: fx.system(launchd))
        let refusal = StartupManager.Outcome.refused("Sauber only removes launch agents in ~/Library/LaunchAgents.")

        // /Library/LaunchAgents belongs to the whole Mac.
        var shared = try agent(fx, "com.vendor.shared", in: fx.sharedAgents, source: .sharedAgents)
        #expect(await manager.remove(shared) == refusal)
        // Claiming it is a user agent does not help: the folder is checked.
        shared.source = .userAgents
        shared.canRemove = true
        #expect(await manager.remove(shared) == refusal)
        #expect(!manager.canRemove(shared))

        // A property list somewhere else in the home folder.
        let elsewhere = try agent(fx, "local.elsewhere", in: fx.home.appendingPathComponent("Documents"))
        #expect(await manager.remove(elsewhere) == refusal)

        // A path that climbs out of the folder.
        var climbing = try agent(fx, "local.climbing")
        climbing.path = fx.userAgents.path + "/../../Documents/local.elsewhere.plist"
        #expect(await manager.remove(climbing) == refusal)

        // A daemon.
        var daemon = try agent(fx, "com.example.daemon", in: fx.daemons, source: .daemons)
        daemon.kind = .launchDaemon
        #expect(await manager.remove(daemon) == refusal)

        #expect(await launchd.changes.isEmpty)
        let elsewherePath = try #require(elsewhere.path)
        #expect(FSScan.exists(URL(fileURLWithPath: elsewherePath)))
        #expect(FSScan.exists(fx.sharedAgents.appendingPathComponent("com.vendor.shared.plist")))
    }

    // MARK: - The demo

    @Test func theDemoChangesNothing() async throws {
        let fx = try StartupFixture()
        defer { fx.cleanUp() }
        let item = try agent(fx)
        let file = URL(fileURLWithPath: try #require(item.path))
        let launchd = FakeLaunchd(guiJobs: ["local.backup-sync": (4242, nil)])
        let helper = FakeHelper()
        let context = AppContext(
            env: SystemEnvironment(home: fx.home, root: fx.root, isDemo: true),
            paths: AppPaths(support: fx.home.appendingPathComponent("Library/Application Support/Sauber")),
            settings: SettingsStore(file: nil), log: ActivityLog(directory: nil), journal: TrashJournal(file: nil), helper: helper)
        let manager = StartupManager(context: context, system: fx.system(launchd))

        #expect(await manager.setEnabled(item, false) == .changed(isOn: false, note: nil))
        #expect(await manager.remove(item) == .removed)
        #expect(await launchd.calls.isEmpty)
        #expect(await helper.tasks.isEmpty)
        #expect(FSScan.exists(file))
        #expect(await launchd.isLoaded("local.backup-sync"))
    }
}
