import Foundation
import Synchronization
import Testing
@testable import SauberCore
@testable import SauberUI

/// The guide that stays beside System Settings while Full Disk Access is turned on, on a
/// made-up home whose guarded folder the test locks and unlocks. No real System Settings is
/// opened and no panel is drawn.
@MainActor @Suite struct AccessGuideControllerTests {
    private final class Calls: Sendable {
        let opened = Mutex(0)
        let reopened = Mutex(0)
        let activated = Mutex(0)
    }

    private func make(firstRunDone: Bool = false, canReopen: Bool = true) throws -> (AppHome, AppModel, Calls, URL) {
        let home = try AppHome()
        let mail = home.home.appendingPathComponent("Library/Mail")
        try FileManager.default.createDirectory(at: mail, withIntermediateDirectories: true)
        try lock(mail)
        let context = home.context()
        context.settings.update { $0.hasFinishedFirstRun = firstRunDone }
        let app = AppModel(context: context)
        let calls = Calls()
        var system = AccessGuideController.System()
        system.openSettings = { _ in calls.opened.withLock { $0 += 1 } }
        system.settingsFrame = { CGRect(x: 100, y: 100, width: 700, height: 600) }
        system.frontApp = { AccessGuide.settingsBundleID }
        system.reopen = { _ in
            calls.reopened.withLock { $0 += 1 }
            return canReopen
        }
        system.activate = { calls.activated.withLock { $0 += 1 } }
        system.showsPanel = false
        system.tick = .milliseconds(5)
        system.doneFor = .milliseconds(5)
        app.accessGuide.system = system
        return (home, app, calls, mail)
    }

    private func lock(_ folder: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
    }

    private func unlock(_ folder: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
    }

    private func wait(_ what: () -> Bool) async {
        for _ in 0 ..< 400 where !what() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func itOpensSystemSettingsAndAsksForTheSwitch() async throws {
        let (home, app, calls, mail) = try make()
        defer { try? unlock(mail); home.remove() }
        app.accessGuide.start()
        #expect(calls.opened.withLock { $0 } == 1)
        #expect(app.accessGuide.isRunning)
        #expect(app.accessGuide.step == .turnOn)
        // Asking again brings System Settings forward and starts no second guide.
        app.accessGuide.start()
        #expect(calls.opened.withLock { $0 } == 2)
        app.accessGuide.stop()
        #expect(!app.accessGuide.isRunning)
    }

    @Test func itGoesOnByItselfWhenAccessAppears() async throws {
        let (home, app, calls, mail) = try make()
        defer { try? unlock(mail); home.remove() }
        app.beginFirstRun()
        #expect(app.showsOnboarding)
        app.accessGuide.start()
        try unlock(mail)
        await wait { !app.accessGuide.isRunning }
        #expect(app.access.fullDiskAccess == .granted)
        #expect(!app.accessGuide.isRunning)
        #expect(calls.activated.withLock { $0 } == 1)
        // The first run is over and the scan was started.
        #expect(!app.showsOnboarding)
        #expect(app.settings.value.hasFinishedFirstRun)
    }

    @Test func sayingTheSwitchIsOnAsksToReopenAndBackUndoesIt() async throws {
        let (home, app, calls, mail) = try make()
        defer { try? unlock(mail); home.remove() }
        app.accessGuide.start()
        app.accessGuide.saysItIsOn()
        #expect(app.accessGuide.step == .reopen)
        app.accessGuide.back()
        #expect(app.accessGuide.step == .turnOn)
        app.accessGuide.saysItIsOn()
        app.accessGuide.reopen()
        #expect(calls.reopened.withLock { $0 } == 1)
        #expect(!app.accessGuide.cannotReopen)
        app.accessGuide.stop()
    }

    @Test func whenSauberCannotReopenItselfItSaysToDoItByHand() async throws {
        let (home, app, _, mail) = try make(canReopen: false)
        defer { try? unlock(mail); home.remove() }
        app.accessGuide.start()
        app.accessGuide.saysItIsOn()
        app.accessGuide.reopen()
        #expect(app.accessGuide.cannotReopen)
        app.accessGuide.stop()
    }

    @Test func sayingItIsOnWhenItReallyIsEndsTheGuide() async throws {
        let (home, app, _, mail) = try make(firstRunDone: true)
        defer { try? unlock(mail); home.remove() }
        app.accessGuide.start()
        try unlock(mail)
        app.accessGuide.saysItIsOn()
        #expect(app.accessGuide.step == .done)
        await wait { !app.accessGuide.isRunning }
        #expect(!app.accessGuide.isRunning)
    }

    @Test func closingSystemSettingsEndsTheGuide() async throws {
        let (home, app, _, mail) = try make(firstRunDone: true)
        defer { try? unlock(mail); home.remove() }
        let open = Mutex(true)
        app.accessGuide.system.settingsFrame = { open.withLock { $0 } ? CGRect(x: 0, y: 0, width: 700, height: 600) : nil }
        app.accessGuide.system.frontApp = { open.withLock { $0 } ? AccessGuide.settingsBundleID : "com.apple.finder" }
        app.accessGuide.start()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(app.accessGuide.isRunning)
        open.withLock { $0 = false }
        await wait { !app.accessGuide.isRunning }
        #expect(!app.accessGuide.isRunning)
        #expect(app.access.fullDiskAccess == .missing)
    }

    @Test func theSampleDataOpensNothing() async throws {
        let app = AppModel(context: .demo())
        let opened = Mutex(0)
        app.accessGuide.system.openSettings = { _ in opened.withLock { $0 += 1 } }
        app.accessGuide.start()
        #expect(opened.withLock { $0 } == 0)
        #expect(!app.accessGuide.isRunning)
    }
}
