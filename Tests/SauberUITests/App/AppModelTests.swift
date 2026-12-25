import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

@MainActor @Suite struct AppModelTests {
    /// The sample data adds up to the figures in the mockups, whichever part supplies them.
    @Test func theDemoShowsTheFiguresOfTheMockups() {
        let app = AppModel(context: .demo())
        app.loadDemo(.results)
        #expect(app.size(app.safeBytes) == "183.3 GB")
        #expect(app.size(app.reviewBytes) == "125.5 GB")
        #expect(app.size(app.keepBytes) == "491.1 GB")
        #expect(app.size(app.freeAfterCleaning) == "378.1 GB")
        #expect(app.developer.sidebarBadge == "267.8 GB")
        #expect(app.systemJunk.sidebarBadge == "18.6 GB")
        #expect(app.largeFiles.sidebarBadge == "22.4 GB")
        #expect(app.applications.sidebarBadge == "6 updates")
        #expect(app.startup.sidebarBadge == "2 new")
        #expect(app.startup.newStartupItemNames == ["backup-sync", "Seat Planner Helper"])
    }

    @Test func theDemoCleanEndsWithTheMockupsNumbers() async {
        let app = AppModel(context: .demo())
        app.loadDemo(.results)
        await app.cleanSelected()
        #expect(app.phase == .done)
        #expect(app.cleanSummary?.removedItems == 3124)
        #expect(app.size(app.volume.freeBytes) == "378.1 GB")
    }

    @Test func turningASectionOffTakesItOutOfTheFigure() {
        let app = AppModel(context: .demo())
        app.loadDemo(.results)
        app.systemJunk.setAllSelected(false)
        #expect(app.size(app.safeBytes) == "164.7 GB")
        app.systemJunk.setAllSelected(true)
        #expect(app.size(app.safeBytes) == "183.3 GB")
    }

    @Test func anUpdateWaitsWhileAScanRuns() {
        let app = AppModel(context: .demo())
        app.loadDemo(.results)
        #expect(!app.updates.isBusy())
        app.loadDemo(.scanning)
        #expect(app.updates.isBusy())
    }

    @Test func everySectionButTheOverviewHasAModel() {
        let app = AppModel(context: .demo())
        #expect(app.sections.map(\.section) == SectionID.allCases.filter { $0 != .overview })
    }
}
