import Darwin
import Foundation
import Synchronization
import Testing
@testable import SauberCore

@Suite struct DiskMapScannerTests {
    /// A small home with something in every state.
    private func populated() throws -> DiskMapFixture {
        let fixture = try DiskMapFixture()
        // Kept.
        try fixture.file("Documents/letter.txt", bytes: 8192)
        try fixture.file("Library/Application Support/App/store.db", bytes: 16_384)
        try fixture.file("Projects/plain/build/plan.txt", bytes: 4096)
        // Safe: rebuilt by apps and tools.
        try fixture.file("Library/Caches/com.example.app/data.bin", bytes: 32_768)
        try fixture.file("Library/Caches/go-build/aa/object", bytes: 8192)
        try fixture.file("Library/Logs/Example/run.log", bytes: 8192)
        try fixture.file("Library/Developer/Xcode/DerivedData/App-abc/Build/app.o", bytes: 16_384)
        try fixture.file(".gradle/caches/modules/lib.jar", bytes: 16_384)
        try fixture.file(".gradle/gradle.properties", bytes: 4096)
        // A project nobody touched for three months: its build folder is safe.
        try fixture.text("Projects/old/Cargo.toml", "[package]")
        try fixture.file("Projects/old/src/main.rs", bytes: 4096)
        try fixture.file("Projects/old/target/debug/app", bytes: 65_536)
        fixture.age("Projects/old", days: 90)
        // A project in use: its build folder is worth a look.
        try fixture.text("Projects/new/Cargo.toml", "[package]")
        try fixture.file("Projects/new/src/main.rs", bytes: 4096)
        try fixture.file("Projects/new/target/debug/app", bytes: 32_768)
        // The user's own files: worth a look once they are large and old.
        try fixture.file("Movies/old-recording.mov", bytes: 65_536)
        fixture.age("Movies/old-recording.mov", days: 400)
        try fixture.file("Movies/new-recording.mov", bytes: 65_536)
        try fixture.file("Downloads/Tool.dmg", bytes: 8192)
        fixture.age("Downloads/Tool.dmg", days: 60)
        try fixture.file("Downloads/notes.txt", bytes: 4096)
        return fixture
    }

    private func bytes(_ url: URL) -> Int64 { FSScan.measure(url).bytes }

    // MARK: - Sizes

    @Test func theTreeAddsUpToWhatIsOnDisk() async throws {
        let fixture = try populated()
        let context = fixture.context()
        let home = context.env.home
        let root = await DiskMapScanner(context: context).tree(of: home)

        #expect(root.path == home.path)
        #expect(root.kind == .folder)
        #expect(root.bytes == bytes(home))
        #expect(root.bytes > 0)
        for name in ["Library", "Projects", "Movies", "Downloads", "Documents", ".gradle"] {
            let url = home.appendingPathComponent(name)
            #expect(root.node(atPath: url.path)?.bytes == bytes(url), "\(name)")
        }
        // Deeper, too.
        let caches = home.appendingPathComponent("Library/Caches")
        #expect(root.node(atPath: caches.path)?.bytes == bytes(caches))
    }

    @Test func everyNodeIsTheSumOfItsStatesAndOfItsChildren() async throws {
        let fixture = try populated()
        let context = fixture.context()
        let root = await DiskMapScanner(context: context).tree(of: context.env.home)
        for node in root.everyNode {
            #expect(node.keepBytes + node.reviewBytes + node.safeBytes == node.bytes, "\(node.path)")
            guard node.kind == .folder, node.childrenLoaded else { continue }
            let children = node.children
            // A folder's own entry takes no room on this disk, so its children are all of it.
            #expect(children.reduce(0) { $0 + $1.safeBytes } == node.safeBytes, "\(node.path)")
            #expect(children.reduce(0) { $0 + $1.reviewBytes } == node.reviewBytes, "\(node.path)")
            #expect(children.reduce(0) { $0 + $1.bytes } <= node.bytes, "\(node.path)")
        }
        // Children are listed largest first.
        for node in root.everyNode where node.children.count > 1 {
            let sizes = node.children.map(\.bytes)
            #expect(sizes == sizes.sorted(by: >), "\(node.path)")
        }
    }

    @Test func aFileWithTwoNamesIsCountedOnce() async throws {
        let fixture = try DiskMapFixture()
        let original = try fixture.file("Documents/a/big.bin", bytes: 65_536)
        try fixture.folder("Documents/b")
        try FileManager.default.linkItem(at: original, to: fixture.url("Documents/b/same.bin"))
        let context = fixture.context()
        let root = await DiskMapScanner(context: context).tree(of: context.env.home)
        let documents = context.env.home.appendingPathComponent("Documents")
        #expect(root.node(atPath: documents.path)?.bytes == bytes(documents))
        #expect(root.bytes < 2 * 65_536)
    }

    // MARK: - States

    @Test func statesFollowTheTable() async throws {
        let fixture = try populated()
        let context = fixture.context()
        let home = context.env.home
        let root = await DiskMapScanner(context: context).tree(of: home)
        func node(_ path: String) -> DiskMapNode? { root.node(atPath: home.appendingPathComponent(path).path) }

        #expect(node("Library/Caches")?.uniformState == .safe)
        #expect(node("Library/Logs")?.uniformState == .safe)
        #expect(node("Library/Application Support")?.uniformState == .keep)
        #expect(node("Library/Developer/Xcode")?.uniformState == .safe)
        #expect(node("Documents")?.uniformState == .keep)
        #expect(node("Projects/plain")?.uniformState == .keep)

        // Build folders: safe in the project left alone, worth a look in the one in use.
        #expect(node("Projects/old/target")?.uniformState == .safe)
        #expect(node("Projects/old/src")?.uniformState == .keep)
        #expect(node("Projects/new/target")?.uniformState == .review)
        #expect(node("Projects/old/target")?.reason?.contains("30 days") == true)
        // The folder that was waiting for its project's age has its children settled too.
        #expect(node("Projects/old/target/debug")?.uniformState == .safe)

        // The user's own files.
        #expect(node("Movies/old-recording.mov")?.uniformState == .review)
        #expect(node("Movies/new-recording.mov")?.uniformState == .keep)
        #expect(node("Downloads/Tool.dmg")?.uniformState == .review)
        #expect(node("Downloads/notes.txt")?.uniformState == .keep)

        // Folders that hold more than one state say how much of each.
        let gradle = try #require(node(".gradle"))
        #expect(gradle.isMixed)
        #expect(gradle.safeBytes == bytes(home.appendingPathComponent(".gradle/caches")))
        #expect(gradle.keepBytes == gradle.bytes - gradle.safeBytes)
        let movies = try #require(node("Movies"))
        #expect(movies.reviewBytes == bytes(home.appendingPathComponent("Movies/old-recording.mov")))
        let projects = try #require(node("Projects"))
        #expect(projects.safeBytes == bytes(home.appendingPathComponent("Projects/old/target")))
        #expect(projects.reviewBytes == bytes(home.appendingPathComponent("Projects/new/target")))
    }

    @Test func aNodeNamesTheSectionThatDealsWithIt() async throws {
        let fixture = try populated()
        let context = fixture.context()
        let home = context.env.home
        let root = await DiskMapScanner(context: context).tree(of: home)
        func section(_ path: String) -> SectionID? { root.node(atPath: home.appendingPathComponent(path).path)?.section }

        #expect(section("Library/Caches") == .systemJunk)
        #expect(section("Library/Caches/com.example.app") == .systemJunk)
        #expect(section("Library/Caches/go-build") == .developer)
        #expect(section("Library/Logs") == .systemJunk)
        #expect(section("Library/Developer") == .developer)
        #expect(section(".gradle") == .developer)
        #expect(section("Projects") == .developer)
        #expect(section("Movies") == .largeFiles)
        #expect(section("Downloads") == .largeFiles)
        #expect(section("Movies/old-recording.mov") == .largeFiles)
        // Nothing to clear, or more than one section: nothing to offer.
        #expect(section("Documents") == nil)
        #expect(section("Movies/new-recording.mov") == nil)
        #expect(section("Library") == nil)
        #expect(root.section == nil)
    }

    @Test func theReportCarriesTheHomeFoldersTotals() async throws {
        let fixture = try populated()
        let context = fixture.context()
        let report = await DiskMapScanner(context: context).scan()
        #expect(report.totals.foundBytes == bytes(context.env.home))
        #expect(report.totals.safeBytes == report.root.safeBytes)
        #expect(report.totals.reviewBytes == report.root.reviewBytes)
        #expect(report.totals.safeBytes > 0)
        #expect(report.totals.reviewBytes > 0)
        #expect(report.totals.items == report.root.sortedChildren.count)
        #expect(report.headline == "\(ByteFormat.string(report.root.bytes)) in your home folder")
        #expect(report.attention == nil)
    }

    // MARK: - The shape of the tree

    @Test func smallChildrenAreFoldedIntoOneNode() async throws {
        let fixture = try DiskMapFixture()
        for i in 1...20 { try fixture.file("Documents/file-\(i).bin", bytes: i * 8192) }
        let context = fixture.context()
        let documents = context.env.home.appendingPathComponent("Documents")
        let node = await DiskMapScanner(context: context).tree(of: documents)

        #expect(node.files == 20)
        #expect(node.children.count == DiskMapScanner.childLimit + 1)
        let smaller = try #require(node.children.first { $0.kind == .smaller })
        #expect(smaller.itemCount == 20 - DiskMapScanner.childLimit)
        #expect(smaller.name == "7 smaller items")
        #expect(smaller.path == documents.path)
        // The thirteen biggest files are listed by name.
        let listed = Set(node.children.filter { $0.kind == .file }.map(\.name))
        #expect(listed == Set((8...20).map { "file-\($0).bin" }))
        #expect(node.children.reduce(0) { $0 + $1.bytes } == node.bytes)
        #expect(smaller.keepBytes == smaller.bytes)
    }

    @Test func foldersBelowTheListedLevelsAreMeasuredButNotListed() async throws {
        let fixture = try DiskMapFixture()
        try fixture.file("a/b/c/d/e/f/deep.bin", bytes: 32_768)
        try fixture.file("a/b/c/d/e/f/Caches-like/x.bin", bytes: 8192)
        let context = fixture.context()
        let home = context.env.home
        let scanner = DiskMapScanner(context: context)
        let root = await scanner.tree(of: home, levels: 4)

        let d = try #require(root.node(atPath: home.appendingPathComponent("a/b/c/d").path))
        #expect(!d.childrenLoaded)
        #expect(d.children.isEmpty)
        #expect(d.bytes == bytes(home.appendingPathComponent("a/b/c/d")))
        #expect(d.canZoom)
        #expect(root.node(atPath: home.appendingPathComponent("a/b/c/d/e").path) == nil)
        // The home folder is drawn from what is listed; the folder four levels down is not.
        #expect(!root.needsListing(levels: 3))

        // Going into it lists the next levels.
        let deeper = await scanner.tree(of: home.appendingPathComponent("a/b/c/d"))
        #expect(deeper.bytes == d.bytes)
        #expect(deeper.childrenLoaded)
        #expect(deeper.node(atPath: home.appendingPathComponent("a/b/c/d/e/f/deep.bin").path)?.kind == .file)
    }

    @Test func goingIntoAFolderKeepsTheStatesItHadFromAbove() async throws {
        let fixture = try populated()
        let context = fixture.context()
        let home = context.env.home
        let scanner = DiskMapScanner(context: context)
        // Inside a cache, inside a stale build folder, and inside a fresh one.
        let cache = await scanner.tree(of: home.appendingPathComponent("Library/Caches/com.example.app"))
        #expect(cache.uniformState == .safe)
        #expect(cache.section == .systemJunk)
        let stale = await scanner.tree(of: home.appendingPathComponent("Projects/old/target"))
        #expect(stale.uniformState == .safe)
        #expect(stale.children.allSatisfy { $0.uniformState == .safe })
        let fresh = await scanner.tree(of: home.appendingPathComponent("Projects/new/target/debug"))
        #expect(fresh.uniformState == .review)
        // And a project scanned on its own still dates its build folder.
        let project = await scanner.tree(of: home.appendingPathComponent("Projects/old"))
        #expect(project.safeBytes == bytes(home.appendingPathComponent("Projects/old/target")))
    }

    @Test func aScanFromTheTopOfTheDiskStillKnowsTheHomeFolder() async throws {
        let fixture = try populated()
        try FileManager.default.createDirectory(
            at: fixture.root.appendingPathComponent("Library/Caches/system"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 8192).write(to: fixture.root.appendingPathComponent("Library/Caches/system/blob"))
        let context = fixture.context()
        let disk = await DiskMapScanner(context: context).tree(of: context.env.root)

        #expect(disk.bytes == bytes(context.env.root))
        let home = try #require(disk.node(atPath: context.env.home.path))
        #expect(home.safeBytes > 0)
        #expect(home.reviewBytes > 0)
        // Only the home folder is classified: a cache elsewhere on the disk is not Sauber's to judge.
        let outside = try #require(disk.node(atPath: context.env.root.appendingPathComponent("Library").path))
        #expect(outside.uniformState == .keep)
        #expect(disk.safeBytes == home.safeBytes)
    }

    @Test func anotherDiskMountedInsideIsNotCounted() throws {
        let fixture = try DiskMapFixture()
        try fixture.file("Disk/big.bin", bytes: 65_536)
        let context = fixture.context()
        func measure(devices: Set<Int32>) -> DiskMapMeasured {
            let classifier = DiskMapClassifier(env: context.env, settings: context.settings.value)
            let plan = DiskMapPlan(
                classifier: classifier, levels: 4, childLimit: 13, skipped: [], devices: devices, links: DiskMapLinks())
            let disk = context.env.home.appendingPathComponent("Disk")
            return DiskMapWalker(plan: plan).walk(disk, level: 1, origin: .root(classifier.start(at: disk)))
        }
        var st = stat()
        #expect(lstat(fixture.home.path, &st) == 0)
        #expect(measure(devices: [Int32(st.st_dev)]).sums.total >= 65_536)
        // The same folder, had it been on a disk of its own.
        let elsewhere = measure(devices: [Int32(st.st_dev) &+ 1])
        #expect(elsewhere.sums.total < 65_536)
        #expect(elsewhere.node?.files == 0)
    }

    @Test func aBuildFolderFollowsTheWholeRepositoryAroundIt() async throws {
        let fixture = try DiskMapFixture()
        for repository in ["quiet", "busy"] {
            try fixture.folder("Projects/\(repository)/.git")
            try fixture.text("Projects/\(repository)/packages/a/package.json", "{}")
            try fixture.file("Projects/\(repository)/packages/a/node_modules/dep/index.js", bytes: 32_768)
            try fixture.file("Projects/\(repository)/packages/b/index.js")
            fixture.age("Projects/\(repository)", days: 90)
        }
        try fixture.file("Projects/busy/packages/b/index.js", bytes: 100)
        // Only looking at a project in Finder is not work on it.
        try fixture.file("Projects/quiet/.DS_Store")
        let context = fixture.context()
        let home = context.env.home
        let scanner = DiskMapScanner(context: context)
        let root = await scanner.tree(of: home, levels: 7)
        func modules(_ repository: String) -> URL {
            home.appendingPathComponent("Projects/\(repository)/packages/a/node_modules")
        }
        let quiet = try #require(root.node(atPath: modules("quiet").path))
        #expect(quiet.uniformState == .safe)
        #expect(quiet.section == .developer)
        #expect(quiet.reason?.contains("has not changed for 30 days") == true)
        #expect(quiet.everyNode.allSatisfy { $0.uniformState == .safe && $0.reason == quiet.reason })
        let busy = try #require(root.node(atPath: modules("busy").path))
        #expect(busy.uniformState == .review)
        #expect(busy.reason?.contains("worked on in the last 30 days") == true)
        #expect(root.safeBytes == bytes(modules("quiet")))
        #expect(root.reviewBytes == bytes(modules("busy")))
        #expect(root.everyNode.allSatisfy { $0.undecidedBytes == 0 })

        // Going into one package gives the same answer as seeing it from home.
        let quietPackage = await scanner.tree(of: modules("quiet").deletingLastPathComponent())
        #expect(quietPackage.safeBytes == quiet.bytes)
        let busyPackage = await scanner.tree(of: modules("busy").deletingLastPathComponent())
        #expect(busyPackage.safeBytes == 0)
        #expect(busyPackage.reviewBytes == busy.bytes)
    }

    @Test func aCacheSaysHowMuchOfItIsLeftAlone() async throws {
        let fixture = try DiskMapFixture()
        try fixture.file("Library/Caches/com.example.app/data", bytes: 32_768)
        try fixture.file("Library/Caches/JetBrains/LocalHistory/changes", bytes: 16_384)
        let context = fixture.context()
        let caches = context.env.home.appendingPathComponent("Library/Caches")
        let node = await DiskMapScanner(context: context).tree(of: caches)
        #expect(node.safeBytes == bytes(caches.appendingPathComponent("com.example.app")))
        #expect(node.keepBytes == bytes(caches.appendingPathComponent("JetBrains")))
        #expect(node.section == .systemJunk)
        #expect(node.reason == nil)
        let kept = try #require(node.node(atPath: caches.appendingPathComponent("JetBrains").path))
        #expect(kept.section == nil)
        #expect(kept.reason?.contains("more than a cache") == true)
    }

    @Test func whatIsExcludedInsideABuildFolderIsKept() async throws {
        let fixture = try DiskMapFixture()
        try fixture.text("Projects/old/Cargo.toml", "[package]")
        try fixture.file("Projects/old/target/debug/app", bytes: 65_536)
        try fixture.file("Projects/old/target/keep/model.bin", bytes: 32_768)
        fixture.age("Projects/old", days: 90)
        let context = fixture.context { $0.exclusions = ["~/Projects/old/target/keep"] }
        let home = context.env.home
        let root = await DiskMapScanner(context: context).tree(of: home)
        let excluded = home.appendingPathComponent("Projects/old/target/keep")
        let target = try #require(root.node(atPath: home.appendingPathComponent("Projects/old/target").path))
        #expect(root.node(atPath: excluded.path)?.uniformState == .keep)
        #expect(root.node(atPath: excluded.path)?.section == nil)
        #expect(target.keepBytes == bytes(excluded))
        #expect(target.safeBytes == target.bytes - target.keepBytes)
        #expect(target.safeBytes >= 65_536)
        #expect(target.reason == nil)
        #expect(root.safeBytes == target.safeBytes)
    }

    // MARK: - Failing closed

    @Test func aFolderThatCannotBeReadIsShownAsSuch() async throws {
        let fixture = try populated()
        let locked = try fixture.folder("Private")
        try fixture.file("Private/secret.bin", bytes: 65_536)
        #expect(chmod(locked.path, 0o000) == 0)
        defer { chmod(locked.path, 0o755) }

        let context = fixture.context()
        let home = context.env.home
        let report = await DiskMapScanner(context: context).scan()
        let node = try #require(report.root.node(atPath: home.appendingPathComponent("Private").path))
        #expect(node.unreadable)
        #expect(!node.canZoom)
        // What is inside could not be measured, and none of it is called clearable.
        #expect(node.bytes < 65_536)
        #expect(node.clearableBytes == 0)
        #expect(report.root.unreadableInside == 1)
        #expect(report.attention?.text == "1 folder not read")
        // The rest of the scan went on.
        #expect(report.root.node(atPath: home.appendingPathComponent("Library/Caches").path)?.uniformState == .safe)
    }

    @Test func aFolderThatIsNotThereComesBackUnreadable() async throws {
        let fixture = try DiskMapFixture()
        let context = fixture.context()
        let missing = context.env.home.appendingPathComponent("nowhere")
        let node = await DiskMapScanner(context: context).tree(of: missing)
        #expect(node.unreadable)
        #expect(node.bytes == 0)
        #expect(node.children.isEmpty)
    }

    @Test func aScanChangesNothing() async throws {
        let fixture = try populated()
        let before = fixture.inventory()
        let context = fixture.context()
        _ = await DiskMapScanner(context: context).scan()
        _ = await DiskMapScanner(context: context).tree(of: context.env.home.appendingPathComponent("Projects/old"))
        #expect(fixture.inventory() == before)
        // Nothing was removed, moved to the Trash or written to the log.
        #expect(await context.journal.restorable().isEmpty)
        #expect(await context.log.entries().isEmpty)
    }

    @Test func aCancelledScanStops() async throws {
        let fixture = try populated()
        let context = fixture.context()
        let home = context.env.home
        let task = Task { await DiskMapScanner(context: context).tree(of: home) }
        task.cancel()
        let node = await task.value
        // Whatever it got to, it is still a tree of the folder that was asked for.
        #expect(node.path == home.path)
    }

    @Test func progressNamesFoldersAndCountsUp() async throws {
        let fixture = try populated()
        let context = fixture.context()
        let seen = Seen()
        let root = await DiskMapScanner(context: context).tree(of: context.env.home) { seen.add($0) }
        let all = seen.all
        #expect(!all.isEmpty)
        #expect(all.allSatisfy { $0.path.hasPrefix("~") })
        #expect(all.last?.finished == all.last?.total)
        #expect(all.last?.measuredBytes == root.bytes)
        #expect(all.map(\.finished) == all.map(\.finished).sorted())
    }

    // MARK: - The demo

    @Test func theDemoNeverReadsTheDisk() async {
        let context = AppContext.demo(developer: true)
        let scanner = DiskMapScanner(context: context)
        let report = await scanner.scan()
        #expect(report == DiskMapReport.demo(developer: true))
        // A folder of the sample tree is answered from the sample tree.
        let library = await scanner.tree(of: context.env.home.appendingPathComponent("Library"))
        #expect(ByteFormat.string(library.bytes) == "148.9 GB")
        #expect(library.children.count == 7)
        // A folder that is not in it does not make the scanner look at the real disk.
        let real = await scanner.tree(of: URL(fileURLWithPath: NSTemporaryDirectory()))
        #expect(real.bytes == 0)
        #expect(real.children.isEmpty)
    }
}

/// Collects progress reports from the tasks of a scan.
private final class Seen: Sendable {
    private let reports = Mutex<[DiskMapProgress]>([])

    func add(_ p: DiskMapProgress) {
        reports.withLock { $0.append(p) }
    }

    var all: [DiskMapProgress] {
        reports.withLock { $0 }
    }
}
