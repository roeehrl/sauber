import Foundation
import Testing
@testable import SauberCore

@Suite struct DiskMapReportTests {
    private let home = "/Users/you"

    private func size(_ node: DiskMapNode?) -> String { ByteFormat.string(node?.bytes ?? -1) }

    @Test func theOrdinaryMacAgreesWithWhatTheSectionsFind() throws {
        let report = DiskMapReport.demo()
        #expect(report.headline == "358.7 GB in your home folder")
        #expect(Int((report.shareOfVolume * 100).rounded()) == 79)
        #expect(report.root.sortedChildren.map(\.title) == [
            "Pictures", "Library", "Movies", "Documents", "Music", "Downloads", "Desktop", "6 smaller items",
        ])
        #expect(!report.root.everyNode.contains { $0.section == .developer })
        // What is worth a look is what Large & Old Files lists, and what is safe is what
        // System Junk finds, apart from the thumbnails, which are not in the home folder.
        #expect(report.totals.reviewBytes == LargeFilesReport.demo().totals.foundBytes)
        let junk = SystemJunkReport.demo()
        #expect(report.totals.safeBytes == junk.totals.safeBytes - junk[.thumbnailCaches].bytes)
        #expect(report.root.node(at: DiskMapReport.demoSelection())?.path == home + "/Library/Caches")
        for node in report.root.everyNode where !node.children.isEmpty {
            #expect(node.children.reduce(0) { $0 + $1.bytes } == node.bytes, "\(node.id)")
        }
    }

    @Test func aDevelopersHomeFolderAddsUp() {
        let report = DiskMapReport.demo(developer: true)
        #expect(report.headline == "706.8 GB in your home folder")
        #expect(report.totals == SectionTotals(
            foundBytes: 706_800_000_000, safeBytes: 168_100_000_000, reviewBytes: 100_400_000_000, items: 14))
        #expect(report.attention == nil)
        #expect(report.volume == .developerDemo)
        // "88% of what is on Macintosh HD"
        #expect(Int((report.shareOfVolume * 100).rounded()) == 88)
        #expect(report.root.path == home)
    }

    @Test func theDemoListsItsItemsLargestFirst() {
        let items = DiskMapReport.demo(developer: true).root.sortedChildren
        #expect(items.map(\.title) == [
            "Projects", "Library", ".colima", "Movies", "Documents", "Pictures", ".gradle", "Downloads", ".android",
            "Music", ".cache", ".claude", "20 smaller items", "Desktop",
        ])
        #expect(items.map { ByteFormat.string($0.bytes) } == [
            "251.6 GB", "148.9 GB", "61.8 GB", "48.3 GB", "41.7 GB", "38.2 GB", "26.4 GB", "24.9 GB", "16.2 GB",
            "14.6 GB", "12.3 GB", "9.6 GB", "8.4 GB", "3.9 GB",
        ])
    }

    @Test func theSelectedBlockIsDeveloper() throws {
        let root = DiskMapReport.demo(developer: true).root
        let developer = try #require(root.node(at: DiskMapReport.demoSelection(developer: true)))
        #expect(developer.path == home + "/Library/Developer")
        #expect(size(developer) == "66.4 GB")
        #expect(ByteFormat.string(developer.safeBytes) == "42.7 GB")
        #expect(developer.reviewBytes == 0)
        #expect(developer.folders == 3)
        #expect(developer.section == .developer)
        #expect(developer.children.map(\.name) == ["Old simulators", "Simulators", "DerivedData", "Old device support", "Device support"])
    }

    @Test func demoStatesFollowTheSections() throws {
        let root = DiskMapReport.demo(developer: true).root
        func node(_ path: String) throws -> DiskMapNode { try #require(root.node(atPath: home + "/" + path)) }
        #expect(try node("Library/Caches").uniformState == .safe)
        #expect(try node("Library/Caches").section == .systemJunk)
        #expect(try node("Library/Logs").uniformState == .safe)
        #expect(try node("Library/Application Support").uniformState == .keep)
        #expect(try node("Pictures").uniformState == .keep)
        #expect(try node("Projects/atlas/target").uniformState == .review)
        #expect(try node("Projects/harbor-api/target").uniformState == .safe)
        #expect(try node(".gradle/caches").uniformState == .safe)
        #expect(try node("Projects").isMixed)
        #expect(try node("Projects").section == .developer)
        #expect(try node("Movies").section == .largeFiles)
        // Library holds things from two sections, so it names neither.
        #expect(try node("Library").section == nil)
    }

    @Test func everyDemoNodeAddsUp() {
        let all = DiskMapReport.demo(developer: true).root.everyNode
        #expect(Set(all.map(\.id)).count == all.count)
        for node in all {
            #expect(node.keepBytes + node.reviewBytes + node.safeBytes == node.bytes, "\(node.id)")
            guard !node.children.isEmpty else { continue }
            #expect(node.children.reduce(0) { $0 + $1.bytes } == node.bytes, "\(node.id)")
            #expect(node.children.reduce(0) { $0 + $1.safeBytes } == node.safeBytes, "\(node.id)")
            #expect(node.children.reduce(0) { $0 + $1.reviewBytes } == node.reviewBytes, "\(node.id)")
        }
    }

    @Test func aReportSurvivesBeingSaved() throws {
        let report = DiskMapReport.demo(developer: true)
        let data = try JSONEncoder().encode(report)
        #expect(try JSONDecoder().decode(DiskMapReport.self, from: data) == report)
    }

    @Test func aReportSaysWhatCouldNotBeRead() {
        var root = DiskMapNode(id: "/h", name: "h", path: "/h", bytes: 10, keepBytes: 10)
        root.unreadableInside = 3
        let report = DiskMapReport(root: root, volume: VolumeInfo(name: "Disk", totalBytes: 100, freeBytes: 60))
        #expect(report.attention == Attention("3 folders not read", tone: .amber))
        #expect(report.shareOfVolume == 0.25)
    }

    // MARK: - Nodes

    @Test func statesOfANode() {
        var node = DiskMapNode(id: "a", name: "a", path: "/a")
        #expect(node.uniformState == .keep)
        node.add(30, .keep)
        #expect(node.uniformState == .keep)
        #expect(!node.isMixed)
        node.add(50, .safe)
        node.add(20, .review)
        #expect(node.isMixed)
        #expect(node.bytes == 100)
        #expect(node.dominantState == .safe)
        #expect(node.clearableBytes == 70)

        let parts = node.parts(largestName: "a")
        #expect(parts.map(\.bytes) == [50, 30, 20])
        #expect(parts.map(\.uniformState) == [.safe, .keep, .review])
        #expect(parts.map(\.name) == ["a", "", ""])
        #expect(parts.allSatisfy { $0.kind == .part && $0.path == "/a" })
        #expect(Set(parts.map(\.id)).count == 3)
    }

    @Test func titlesForNodesWithoutAName() {
        #expect(DiskMapNode(id: "x#0", name: "", path: "/a", kind: .part).title == "Everything else")
        #expect(DiskMapNode(id: "x", name: "", path: "/a/huggingface", kind: .folder).title == "huggingface")
        #expect(DiskMapNode.smallerName(1) == "1 smaller item")
        #expect(DiskMapNode.smallerName(1894) == "1,894 smaller items")
    }

    @Test func findingAndReplacingNodes() throws {
        let root = DiskMapReport.demo(developer: true).root
        let trail = try #require(root.trail(toPath: home + "/Library/Developer"))
        #expect(trail == DiskMapReport.demoSelection(developer: true))
        #expect(root.node(at: [String]())?.id == root.id)
        #expect(root.node(at: ["nowhere"]) == nil)
        #expect(root.trail(toPath: "/elsewhere") == nil)

        var swapped = try #require(root.node(at: trail))
        swapped.children = []
        swapped.name = "Swapped"
        let changed = root.replacing(at: trail, with: swapped)
        #expect(changed.node(at: trail)?.name == "Swapped")
        // The folders above keep the sizes they were measured at.
        #expect(changed.bytes == root.bytes)
        #expect(changed.node(at: [trail[0]])?.bytes == root.node(at: [trail[0]])?.bytes)
    }

    @Test func whatCanBeOpenedAndWhatStillHasToBeListed() {
        let leaf = DiskMapNode(id: "/a/f", name: "f", path: "/a/f", kind: .file, bytes: 5, state: .keep)
        #expect(!leaf.canZoom)

        var unlisted = DiskMapNode(id: "/a/b", name: "b", path: "/a/b", childrenLoaded: false)
        unlisted.add(10, .keep)
        unlisted.add(10, .safe)
        #expect(unlisted.canZoom)

        var allKept = DiskMapNode(id: "/a/c", name: "c", path: "/a/c", childrenLoaded: false)
        allKept.add(10, .keep)

        var folder = DiskMapNode(id: "/a", name: "a", path: "/a", children: [allKept, leaf])
        folder.add(15, .keep)
        // A folder in one state is drawn as one block: nothing in it has to be listed.
        #expect(!folder.needsListing(levels: 3))
        // On show itself, it has to be.
        #expect(allKept.needsListing(levels: 3))

        folder.children.append(unlisted)
        folder.add(10, .keep)
        folder.add(10, .safe)
        #expect(folder.needsListing(levels: 3))
        #expect(!folder.needsListing(levels: 1))

        var locked = unlisted
        locked.unreadable = true
        #expect(!locked.canZoom)
        #expect(!locked.needsListing(levels: 3))
    }
}
