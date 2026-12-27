import AppKit
import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

@MainActor @Suite struct AppModelTests {
    /// The sample data adds up, whichever part supplies a figure.
    @Test func anOrdinaryMacsFiguresAddUp() {
        let app = AppModel(context: .demo())
        app.loadDemo(.results)
        #expect(app.size(app.safeBytes) == "28.4 GB")
        #expect(app.size(app.reviewBytes) == "24.6 GB")
        #expect(app.size(app.keepBytes) == "400.2 GB")
        #expect(app.size(app.freeAfterCleaning) == "69.6 GB")
        #expect(app.systemJunk.sidebarBadge == "28.4 GB")
        #expect(app.largeFiles.sidebarBadge == "24.6 GB")
        #expect(app.startup.sidebarBadge == "2 new")
        #expect(app.startup.newStartupItemNames == ["Free Video Converter", "Pixelbarn Helper"])
        // Its protection, startup and applications screens speak of the same apps and items.
        #expect(app.protection.headline == "No known malware in \(app.applications.totals.items) apps")
        #expect(app.maintenance.report?.activity.first?.result == "\(app.size(app.safeBytes)) safe to clear")
    }

    @Test func aDevelopersMacAddsUpToo() {
        let app = AppModel(context: .demo(developer: true))
        app.loadDemo(.results)
        #expect(app.size(app.safeBytes) == "193.1 GB")
        #expect(app.size(app.reviewBytes) == "127.7 GB")
        #expect(app.size(app.keepBytes) == "479.1 GB")
        #expect(app.developer.sidebarBadge == "267.8 GB")
        #expect(app.maintenance.report?.activity.first?.result == "\(app.size(app.safeBytes)) safe to clear")
    }

    @Test func developerIsOnlyThereForThoseWhoHaveSomeOfIt() {
        let ordinary = AppModel(context: .demo())
        #expect(!ordinary.visibleSections.contains(.developer))
        ordinary.loadDemo(.results)
        #expect(!ordinary.visibleSections.contains(.developer))
        #expect(ordinary.listedSections.map(\.section) == [.systemJunk, .largeFiles])
        // A link still leads there, and it stays in the sidebar while it is open.
        ordinary.open(URL(string: "sauber://developer")!)
        #expect(ordinary.selection == .developer && ordinary.visibleSections.contains(.developer))

        let developer = AppModel(context: .demo(developer: true))
        developer.loadDemo(.results)
        #expect(developer.visibleSections.contains(.developer))
        // The largest first.
        #expect(developer.listedSections.map(\.section) == [.developer, .systemJunk, .largeFiles])
    }

    @Test func buildFoldersAreMentionedOnlyToThoseWhoHaveThem() {
        let ordinary = AppModel(context: .demo())
        ordinary.loadDemo(.results)
        #expect(ordinary.cleanConsequence == "Caches are deleted. Your own files go to the Trash.")
        let developer = AppModel(context: .demo(developer: true))
        developer.loadDemo(.results)
        #expect(developer.cleanConsequence == "Caches and build folders are deleted. Your own files go to the Trash.")
    }

    @Test func theDemoCleanEndsWithWhatItPromised() async {
        let app = AppModel(context: .demo())
        app.demoPace = 0
        app.loadDemo(.results)
        await app.cleanSelected()
        #expect(app.phase == .done && app.cleanProgress == nil)
        #expect(app.hasJustCleaned)
        #expect(app.safeBytes == 0 && app.systemJunk.sidebarBadge == nil, "what was cleared is not offered again")
        #expect(app.cleanSummary?.removedItems == 2163)
        #expect(app.size(app.volume.freeBytes) == "69.6 GB")
    }

    @Test func turningASectionOffTakesItOutOfTheFigure() {
        let app = AppModel(context: .demo(developer: true))
        app.loadDemo(.results)
        app.systemJunk.setAllSelected(false)
        #expect(app.size(app.safeBytes) == "164.7 GB")
        app.systemJunk.setAllSelected(true)
        #expect(app.size(app.safeBytes) == "193.1 GB")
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

    /// A sample app has the icon of the same app on this Mac. An invented one has none, and a
    /// lettered tile is drawn for it.
    @Test func theSampleAppsHaveTheIconsOfTheAppsOnThisMac() throws {
        let app = AppModel(context: .demo())
        app.loadDemo(.results)
        let model = app.applications
        for sample in model.apps {
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: sample.bundleID) != nil
            #expect((model.icon(for: sample) != nil) == installed)
        }
        let invented = try #require(model.apps.first { $0.name == "Pixelbarn" })
        #expect(model.icon(for: invented) == nil)
    }

    @Test func theDemoPlaysAScan() async {
        let app = AppModel(context: .demo())
        app.demoPace = 0
        app.loadDemo(.ready)
        app.startScan()
        #expect(app.phase == .scanning && app.foundSoFar == 0)
        while app.phase == .scanning { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(app.phase == .results)
        #expect(app.size(app.safeBytes) == "28.4 GB")
    }

    @Test func aDemoScanThatIsStoppedStaysStopped() async {
        let app = AppModel(context: .demo())
        app.loadDemo(.ready)
        app.startScan()
        app.stopScan()
        #expect(app.phase == .ready)
        try? await Task.sleep(for: .milliseconds(120))
        #expect(app.phase == .ready)
    }

    @Test func theDemosScanOnlyEverFindsMore() {
        let moments = (0...100).map { DemoScan(progress: Double($0) / 100) }
        #expect(moments.map(\.found) == moments.map(\.found).sorted())
        #expect(moments.first?.found == 0 && moments.last?.found == 1)
        #expect(moments.allSatisfy { !$0.activity.isEmpty && $0.secondsLeft >= 1 })
        for section in SectionID.allCases { #expect(moments.last?.step(of: section) == .finished) }
        // The Scanning picture.
        let app = AppModel(context: .demo())
        app.loadDemo(.scanning)
        #expect(app.size(app.foundSoFar) == "17.9 GB" && app.secondsLeft == 25)
    }
}
