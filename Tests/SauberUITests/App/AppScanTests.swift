import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

/// One scan at a time, and all of it: stopping and starting again, and sections that are
/// already scanning on their own screens.
@MainActor @Suite struct AppScanTests {
    @Test func scanningAgainRightAfterStopLooksAtEverySection() async throws {
        let h = try AppHome()
        defer { h.remove() }
        // A tool that does not end the moment it is told to keeps Developer busy after Stop.
        let started = h.root.appendingPathComponent("started")
        let tools = try h.tool("docker", "trap '' TERM; touch '\(started.path)'; /bin/sleep 1; exit 1")
        let app = makeApp(h.context(tools: [tools]))
        app.startScan()
        #expect(await becomes { FSScan.exists(started) })
        app.stopScan()
        #expect(app.phase == .ready)
        #expect(app.developer.phase.isScanning)
        app.startScan()
        #expect(await becomes { app.phase == .results })
        for m in app.scannedSections { #expect(m.phase == .ready, "\(m.section)") }
        #expect(app.developer.report != nil)
        #expect(app.lastScan != nil)
    }

    @Test func aSectionThatIsAlreadyScanningIsWaitedFor() async {
        let section = FakeSection()
        section.phase = .scanning("~/Developer")
        var ended = false
        let look = Task {
            await AppModel.look(section)
            ended = true
        }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!ended)
        section.phase = .ready
        await look.value
        // The scan that was running counts: there is no second one.
        #expect(section.scans == 0)
    }

    @Test func aScanThatCameToNothingIsDoneAgain() async {
        let section = FakeSection()
        section.phase = .scanning("")
        let look = Task { await AppModel.look(section) }
        try? await Task.sleep(for: .milliseconds(100))
        section.phase = .idle
        await look.value
        #expect(section.scans == 1)
    }

    @Test func theSidebarFollowsTheUnits() {
        let app = AppModel(context: .demo(developer: true))
        app.loadDemo(.results)
        #expect(app.sidebarBadge(for: .developer) == "267.8 GB")
        nonisolated(unsafe) var changed = false
        withObservationTracking {
            _ = app.sidebarBadge(for: .developer)
        } onChange: {
            changed = true
        }
        app.settings.value.units = .binary
        #expect(changed)
        #expect(app.sidebarBadge(for: .developer) != "267.8 GB")
    }
}

/// What an update waits for, and when the app may end with its last window.
@MainActor @Suite struct AppBusyTests {
    @Test func aScanInOneSectionCounts() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let app = makeApp(h.context())
        #expect(!app.isBusy)
        #expect(await happens({ app.updates.isBusy() && app.busyWork == .scan }) { await app.duplicates.scan() })
        #expect(!app.isBusy)
    }

    @Test func emptyingTheTrashCounts() async throws {
        let h = try AppHome()
        defer { h.remove() }
        try h.file(".Trash/old.zip", bytes: 40_000)
        let app = makeApp(h.context())
        await app.stats.refreshTrash()
        #expect(app.stats.trash?.items == 1)
        #expect(await happens({ app.updates.isBusy() && app.busyWork == .other }) { await app.stats.emptyTrash() })
        #expect(!h.exists(".Trash/old.zip"))
        #expect(!app.isBusy)
    }

    @Test func aDeepScanCounts() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let app = makeApp(h.context(tools: [try h.tool("clamscan", "exec /bin/sleep 60")]))
        await app.protection.scan()
        app.protection.startDeepScan()
        #expect(app.protection.isDeepScanning)
        #expect(app.isBusy)
        #expect(app.busyWork == .scan)
        // It only reads, so it does not stand in the way of the Trash.
        #expect(app.canEmptyTrash)
        app.protection.stopDeepScan()
        #expect(await becomes { !app.isBusy })
    }

    @Test func clearingPrivacyTracesCounts() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let history = "Library/Application Support/Google/Chrome/Default/History"
        try h.file(history, bytes: 60_000)
        let app = makeApp(h.context())
        await app.protection.scan()
        app.protection.toggle(try #require(app.protection.clearableTraces.first { $0.id == "chrome" }))
        #expect(await happens({ app.updates.isBusy() && !app.canEmptyTrash }) { await app.protection.clearSelectedTraces() })
        #expect(!h.exists(history))
        #expect(!app.isBusy)
    }

    @Test func aStartupSwitchCounts() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let agent: [String: Any] = ["Label": "com.example.sync", "ProgramArguments": ["/usr/bin/true"], "RunAtLoad": true]
        let folder = h.home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0)
            .write(to: folder.appendingPathComponent("com.example.sync.plist"))
        let app = makeApp(h.context())
        await app.startup.scan()
        let item = try #require(app.startup.report?.items.first)
        #expect(await happens({ app.isBusy }) { await app.startup.setEnabled(item, !item.isOn) })
        #expect(!app.isBusy)
    }

    @Test func theLastWindowDoesNotEndAnUpdate() {
        let app = AppModel(context: .demo())
        app.loadDemo(.results)
        #expect(!app.endsWithLastWindow)
        app.settings.value.showMenuBarItem = false
        #expect(app.endsWithLastWindow)
        for state in [UpdateModel.DemoState.waiting, .installing, .waitingToReopen] {
            app.updates.loadDemo(state)
            #expect(!app.endsWithLastWindow, "\(state)")
            // An update that waited for itself would never begin.
            #expect(!app.updates.isBusy())
        }
        app.updates.loadDemo(.updated)
        #expect(app.endsWithLastWindow)
    }
}
