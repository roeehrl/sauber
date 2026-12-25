import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

/// A clean from the Overview or the menu bar: what it takes, what it leaves and what the
/// app says about it afterwards.
@MainActor @Suite struct AppCleanTests {
    /// An app that has scanned the stand-in home folder, with the row that holds data ticked.
    private func scanned(_ h: AppHome, tickData: Bool = true, _ change: (inout SauberSettings) -> Void = { _ in }) async -> AppModel {
        let context = h.context()
        context.settings.update(change)
        let app = makeApp(context)
        app.startScan()
        _ = await becomes { app.phase == .results }
        if tickData, let row = app.developer.report?.row("ai.sessions") { app.developer.toggle(row) }
        return app
    }

    @Test func rowsThatHoldDataAreLeftOutUnlessTheUserWasAsked() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let app = await scanned(h)
        #expect(app.selectedRowsHoldingData.map(\.title) == ["Session history"])
        #expect(app.dataWarning.contains("Session history"))
        await app.cleanSelected()
        #expect(app.phase == .done)
        #expect(!h.exists(AppHome.cache))
        #expect(h.exists(AppHome.sessions))
        // The tick is the user's: it is still there.
        #expect(app.selectedRowsHoldingData.count == 1)
        #expect(app.cleanedWhereTo.hasPrefix("Nothing went to the Trash"))
    }

    @Test func rowsThatHoldDataGoOnceTheUserSaidYes() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let app = await scanned(h)
        await app.cleanSelected(includingData: true)
        #expect(!h.exists(AppHome.cache))
        #expect(!h.exists(AppHome.sessions))
        #expect(app.cleanedWhereTo == "Your own files went to the Trash, so you can put them back.")
        #expect(app.trashedBytes >= 2_000_000)
        #expect(app.trashedBytes < app.cleanSummary?.freedBytes ?? 0)
    }

    @Test func withOnlyDataSelectedNothingIsCleanedWithoutAsking() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let app = await scanned(h, tickData: false)
        app.developer.setAllSelected(false)
        app.systemJunk.setAllSelected(false)
        app.developer.toggle(try #require(app.developer.report?.row("ai.sessions")))
        await app.cleanSelected()
        #expect(app.phase == .results)
        #expect(h.exists(AppHome.sessions))
        #expect(app.selectedRowsHoldingData.count == 1)
    }

    @Test func withCachesGoingToTheTrashTheAppSaysSo() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let app = await scanned(h, tickData: false) { $0.cacheRemoval = .trash }
        #expect(app.safeBytes > 0)
        // Nothing is promised that only emptying the Trash brings.
        #expect(app.freeAfterCleaning == app.volume.freeBytes)
        #expect(app.cleanConsequence.contains("go to the Trash"))
        await app.cleanSelected()
        #expect(app.cleanedWhereTo == "What was cleared is in the Trash. The space is free once you empty it.")
        #expect(app.trashedBytes == app.cleanSummary?.freedBytes)
    }

    @Test func deletedCachesCountAsFree() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let app = await scanned(h, tickData: false)
        #expect(app.freeAfterCleaning == app.volume.freeBytes + app.safeBytes)
        // Session history goes to the Trash whatever the setting for caches says.
        let before = app.freeAfterCleaning
        app.developer.toggle(try #require(app.developer.report?.row("ai.sessions")))
        #expect(app.freeAfterCleaning == before)
    }

    @Test func whatWasSkippedOrFailedIsNamed() {
        func outcome(_ title: String, skipped: String? = nil, failures: [String] = []) -> CleanOutcome {
            CleanOutcome(id: title, section: .developer, title: title, skipped: skipped, failures: failures)
        }
        #expect(CleanSummary(outcomes: [outcome("Go")]).remarks == nil)
        #expect(CleanSummary(outcomes: [outcome("DerivedData", skipped: "Xcode is open")]).remarks
            == "DerivedData was left alone: Xcode is open.")
        #expect(CleanSummary(outcomes: [
            outcome("DerivedData", skipped: "Xcode is open."), outcome("Chrome", skipped: "Google Chrome is open"),
            outcome("npm", failures: ["~/.npm: not permitted"]),
        ]).remarks == "2 things were left alone, the first because Xcode is open. npm could not be cleared: ~/.npm: not permitted.")
    }

    @Test func aSectionThatIsScanningHoldsTheCleanBack() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let app = await scanned(h, tickData: false)
        #expect(app.canClean)
        let held = await happens({ app.developer.phase.isScanning && !app.canClean && app.sectionAtWork == .developer }) {
            await app.developer.scan()
        }
        #expect(held)
        #expect(app.canClean)

        let rescan = Task { await app.developer.scan() }
        #expect(await becomes { app.developer.phase.isScanning || app.sectionAtWork == nil })
        if app.sectionAtWork != nil {
            await app.cleanSelected()
            #expect(app.phase == .results)
            #expect(h.exists(AppHome.cache))
        }
        await rescan.value
    }

    @Test func theEndOfACleanIsRemembered() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let app = await scanned(h, tickData: false)
        #expect(app.lastClean == nil)
        await app.cleanSelected()
        let ended = try #require(app.lastClean)
        #expect(Fmt.ago(ended, now: ended.addingTimeInterval(3 * 86_400)) == "3 days ago")
    }
}
