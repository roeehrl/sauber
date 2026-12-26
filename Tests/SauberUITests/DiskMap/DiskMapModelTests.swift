import Foundation
import SauberCore
import Testing
@testable import SauberUI

@MainActor
@Suite struct DiskMapModelTests {
    private let home = "/Users/you"

    private func demo() -> DiskMapModel {
        let model = DiskMapModel(context: .demo(developer: true))
        model.loadDemo()
        return model
    }

    // MARK: - The demo

    @Test func theDemoFillsTheScreen() {
        let model = demo()
        #expect(model.phase == .ready)
        #expect(model.totals == DiskMapReport.demo(developer: true).totals)
        #expect(model.headline == "706.8 GB in your home folder")
        #expect(model.sidebarBadge == nil)
        #expect(model.volume.name == "Macintosh HD")
        #expect(model.volumes.count == 1)

        let summary = model.summary(units: .decimal)
        #expect(summary.figure == "706.8 GB")
        #expect(summary.text == "in your home folder, 88% of what is on Macintosh HD. Each block is a folder, sized by what it holds.")

        #expect(model.crumbs.map(\.title) == ["Macintosh HD", "Home"])
        #expect(model.crumbs.map(\.isCurrent) == [false, true])
        #expect(model.currentTitle == "Home")
        #expect(model.items.count == 14)
        #expect(model.items.first?.title == "Projects")

        // Developer in Library is selected.
        #expect(model.selection == DiskMapReport.demoSelection(developer: true))
        #expect(model.focusPath == "~/Library/Developer")
        #expect(model.focusNote(units: .decimal) == "66.4 GB in 3 folders. 42.7 GB of it is safe to clear.")
        #expect(model.focusSection == .developer)
    }

    @Test func theFooterSaysWhatTheSelectionHolds() {
        let model = demo()
        model.select([home + "/Library"])
        #expect(model.focusPath == "~/Library")
        #expect(model.focusNote(units: .decimal) == "148.9 GB. 73.4 GB of it is safe to clear.")
        // Two sections share Library, so there is no single place to send the user.
        #expect(model.focusSection == nil)

        model.select([home + "/Projects"])
        #expect(model.focusNote(units: .decimal) == "251.6 GB. 57.6 GB of it is safe to clear, 46.6 GB is worth a look.")
        #expect(model.focusSection == .developer)

        model.select([home + "/Pictures"])
        #expect(model.focusNote(units: .decimal) == "38.2 GB. Sauber leaves all of it alone.")
        #expect(model.focusSection == nil)

        model.select([home + "/Library", home + "/Library/Caches"])
        #expect(model.focusNote(units: .decimal).hasPrefix("22.3 GB. All of it is safe to clear. Caches hold copies"))
        #expect(model.focusSection == .systemJunk)

        // With nothing selected the footer describes the folder on show.
        model.select([])
        #expect(model.focusPath == "~")
        #expect(model.focusNote(units: .decimal) == "706.8 GB. 168.1 GB of it is safe to clear, 100.4 GB is worth a look.")
    }

    @Test func notesForFoldersThatCouldNotBeRead() {
        var locked = DiskMapNode(id: "/h/Mail", name: "Mail", path: "/h/Mail", unreadable: true)
        #expect(DiskMapModel.note(for: locked, units: .decimal)
            == "0 KB. Sauber could not open it, so this is only what could be measured.")
        locked.unreadable = false
        locked.unreadableInside = 2
        locked.folders = 4
        locked.files = 1
        locked.add(5_000_000_000, .keep)
        #expect(DiskMapModel.note(for: locked, units: .decimal)
            == "5.0 GB in 4 folders and 1 file. Sauber leaves all of it alone. 2 folders in it could not be read, so it may be larger.")
    }

    @Test func percentagesReadWell() {
        #expect(DiskMapModel.percent(706_800, of: 799_900) == "88%")
        #expect(DiskMapModel.percent(1, of: 1000) == "less than 1%")
        #expect(DiskMapModel.percent(0, of: 1000) == "0%")
        #expect(DiskMapModel.percent(5, of: 0) == "0%")
        #expect(DiskMapModel.percent(2000, of: 1000) == "100%")
    }

    // MARK: - Selecting

    @Test func aClickSelectsTheFolderFirstAndThenTheBlock() {
        let model = demo()
        model.select([])
        let library = home + "/Library", developer = library + "/Developer"
        let oldSimulators = [library, developer, developer + "#0"]
        let derivedData = [library, developer, developer + "/Xcode/DerivedData"]

        model.click(oldSimulators)
        #expect(model.selection == [library, developer])
        #expect(model.selected?.name == "Developer")
        // A second click inside the selected folder takes the block itself.
        model.click(oldSimulators)
        #expect(model.selection == oldSimulators)
        #expect(model.selected?.name == "Old simulators")
        // From one block to its neighbour.
        model.click(derivedData)
        #expect(model.selected?.name == "DerivedData")
        // A click somewhere else starts over at the folder.
        model.click([home + "/Projects", home + "/Projects/atlas", home + "/Projects/atlas/target"])
        #expect(model.selected?.name == "atlas")
        // A click on the header of a well takes the top-level folder; a click on nothing clears.
        model.click([library])
        #expect(model.selection == [library])
        model.click([])
        #expect(model.selection.isEmpty)
        #expect(model.selected == nil)
    }

    @Test func selectingSomethingThatIsNotThereChangesNothing() {
        let model = demo()
        model.select([home + "/Nowhere"])
        #expect(model.selection == DiskMapReport.demoSelection(developer: true))
    }

    // MARK: - Going in and out

    @Test func aDoubleClickGoesIntoAFolderAndTheCrumbsLeadBack() {
        let model = demo()
        let library = home + "/Library", developer = library + "/Developer"

        // A double click on a block inside Developer goes into Developer.
        model.zoom(into: [library, developer, developer + "#0"])
        #expect(model.trail == [library, developer])
        #expect(model.selection.isEmpty)
        #expect(model.currentTitle == "Developer")
        #expect(model.crumbs.map(\.title) == ["Macintosh HD", "Home", "Library", "Developer"])
        #expect(model.items.map(\.title) == ["Old simulators", "Simulators", "DerivedData", "Old device support", "Device support"])
        let summary = model.summary(units: .decimal)
        #expect(summary.figure == "66.4 GB")
        #expect(summary.text.hasPrefix("in ~/Library/Developer, 9% of your home folder."))
        #expect(model.focusPath == "~/Library/Developer")

        // Its blocks are not folders: a double click on one goes nowhere.
        model.zoom(into: [developer + "#0"])
        #expect(model.trail == [library, developer])

        // Back up one step: the folder just left is selected.
        model.go(to: model.crumbs[2])
        #expect(model.trail == [library])
        #expect(model.selection == [developer])
        // And home again.
        model.go(to: model.crumbs[1])
        #expect(model.trail.isEmpty)
        #expect(model.selection == [library])
        // The crumb for the folder on show does nothing.
        model.go(to: model.crumbs[1])
        #expect(model.selection == [library])
    }

    @Test func aDoubleClickOnAnUndividedFolderGoesIntoTheFolderAroundIt() {
        let model = demo()
        // "Pictures" holds nothing that is listed, so there is nowhere to go.
        model.zoom(into: [home + "/Pictures"])
        #expect(model.trail.isEmpty)
        // "Caches" in Library is one block: the double click opens Library.
        model.zoom(into: [home + "/Library", home + "/Library/Caches"])
        #expect(model.trail == [home + "/Library"])
    }

    @Test func theDemoNeverLeavesItsSampleData() async {
        let model = demo()
        // Mapping the whole disk, another disk, or scanning again would all read the disk.
        model.go(to: model.crumbs[0])
        model.choose(volume: "/Volumes/Elsewhere")
        await model.rescan()
        model.reveal()
        #expect(model.scope == .home)
        #expect(model.phase == .ready)
        #expect(model.report == DiskMapReport.demo(developer: true))
        #expect(!model.isListingDeeper)
    }

    // MARK: - A real folder

    /// A home folder in a temporary directory with a cache, a document and a deep project.
    private func fixture() throws -> (root: URL, context: AppContext) {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("sauber-diskmap-ui-\(UUID().uuidString)")
        let home = root.appendingPathComponent("Users/tester")
        func file(_ path: String, _ bytes: Int) throws {
            let url = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: bytes).write(to: url)
        }
        try file("Library/Caches/com.example.app/data.bin", 65_536)
        try file("Library/Application Support/App/store.db", 32_768)
        try file("Documents/letter.txt", 16_384)
        try file("Work/a/b/c/d/e/kept.bin", 32_768)
        try file("Work/a/b/c/d/e/Library/x.bin", 8192)
        try file("Work/a/b/c/d/node_modules/dep/index.js", 16_384)
        try "{}".write(to: home.appendingPathComponent("Work/a/b/c/d/package.json"), atomically: true, encoding: .utf8)
        return (root, AppContext.fixture(home: home, root: root))
    }

    @Test func scanningARealFolderFillsTheModel() async throws {
        let (root, context) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DiskMapModel(context: context)
        #expect(model.phase == .idle)
        #expect(model.current == nil)

        await model.scanIfNeeded()
        #expect(model.phase == .ready)
        #expect(model.scope == .home)
        let report = try #require(model.report)
        #expect(report.totals.foundBytes == FSScan.measure(context.env.home).bytes)
        #expect(model.totals.safeBytes == FSScan.measure(context.env.home.appendingPathComponent("Library/Caches")).bytes)
        #expect(model.items.map(\.title).sorted() == ["Documents", "Library", "Work"])
        #expect(model.crumbs.map(\.title) == [model.volume.name, "Home"])
        #expect(model.focusPath == "~")

        // Opening the section again does not scan again.
        await model.scanIfNeeded()
        #expect(model.report == report)
    }

    @Test func goingDeepListsTheNextLevels() async throws {
        let (root, context) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let model = DiskMapModel(context: context)
        await model.scan()
        let home = context.env.home.path
        let steps = ["Work", "Work/a", "Work/a/b", "Work/a/b/c"].map { home + "/" + $0 }

        // Four levels are listed by the scan; the build folder five levels down is not.
        model.zoom(into: [steps[0], steps[1]])
        model.zoom(into: [steps[2], steps[3]])
        #expect(model.trail == steps)
        #expect(model.currentTitle == "c")
        let d = home + "/Work/a/b/c/d"
        #expect(model.current?.childrenLoaded == false)
        #expect(model.items.isEmpty)
        #expect(model.isListingDeeper)

        // The folder on show is read again in the background.
        for _ in 0..<400 where model.isListingDeeper {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!model.isListingDeeper)
        #expect(model.current?.childrenLoaded == true)
        let listed = try #require(model.current?.node(at: [d]))
        #expect(listed.childrenLoaded)
        #expect(listed.children.contains { $0.name == "node_modules" && $0.clearableBytes > 0 })
        #expect(model.crumbs.map(\.title) == [model.volume.name, "Home", "Work", "a", "b", "c"])

        // A rescan keeps the user where they were.
        await model.rescan()
        #expect(model.phase == .ready)
        #expect(model.trail == steps)
    }

    @Test func aHomeFolderThatCannotBeReadIsReportedNotInvented() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sauber-diskmap-ui-\(UUID().uuidString)")
        let context = AppContext.fixture(home: root.appendingPathComponent("Users/nobody"), root: root)
        let model = DiskMapModel(context: context)
        await model.scan()
        #expect(model.phase == .failed("Sauber could not read your home folder."))
        #expect(model.current == nil)
        #expect(model.totals == .zero)
        #expect(model.focusNote(units: .decimal) == "Sauber could not read your home folder.")
    }
}
