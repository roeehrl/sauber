import CoreGraphics
import SauberCore
import Testing
@testable import SauberUI

@Suite struct DiskMapLayoutTests {
    /// The treemap's size in the window.
    private let size = CGSize(width: 630, height: 564)
    private let home = "/Users/you"

    private var drawing: DiskMapDrawing {
        DiskMapLayout.drawing(of: DiskMapReport.demo(developer: true).root, in: size)
    }

    private func leaves(_ d: DiskMapDrawing) -> [DiskMapBlock] {
        d.blocks.filter { if case .leaf = $0.look { true } else { false } }
    }

    private func wells(_ d: DiskMapDrawing) -> [DiskMapBlock] {
        d.blocks.filter { if case .well = $0.look { true } else { false } }
    }

    @Test func topLevelFoldersAreWellsOrSingleBlocks() {
        let d = drawing
        // Folders that hold more than one state are wells; the four that are all "keep" are one block each.
        #expect(Set(wells(d).map(\.title)) == [
            "Projects", "Library", ".colima", "Movies", "Documents", ".gradle", "Downloads", ".cache", ".claude",
            "20 smaller items",
        ])
        let single = leaves(d).filter { $0.path.count == 1 }
        #expect(Set(single.map(\.title)) == ["Pictures", ".android", "Music", "Desktop"])
        #expect(single.allSatisfy { $0.look == .leaf(.keep) && $0.radius == 7 })
    }

    @Test func wellsCarryAHeaderOnlyWhereItFits() throws {
        let d = drawing
        func well(_ title: String) throws -> DiskMapBlock { try #require(wells(d).first { $0.title == title }) }
        #expect(try well("Projects").look == .well(header: true, showsSize: true))
        #expect(try well("Library").look == .well(header: true, showsSize: true))
        // Wide enough for the name, not for the size beside it.
        #expect(try well("Movies").look == .well(header: true, showsSize: false))
        // Too small for a header: the first block carries the name.
        #expect(try well(".claude").look == .well(header: false, showsSize: false))
        let claude = try well(".claude")
        let inside = leaves(d).filter { $0.path.first == claude.path.first }
        #expect(inside.first?.title == ".claude")
    }

    @Test func blocksAreColouredByState() {
        let d = drawing
        func look(_ title: String) -> [DiskMapBlock.Look] { leaves(d).filter { $0.title == title }.map(\.look) }
        #expect(look("Old simulators") == [.leaf(.safe)])
        #expect(look("Simulators") == [.leaf(.keep)])
        #expect(look("Caches") == [.leaf(.safe)])
        #expect(look("Stopped profiles") == [.leaf(.review)])
        #expect(look("Old recordings") == [.leaf(.review)])
        // One "target" is worth a look, the other is safe.
        #expect(Set(look("target")) == [.leaf(.review), .leaf(.safe)])
        #expect(look("tidewater") == [.leaf(.keep)])
    }

    @Test func everythingIsInsideTheMapAndNothingOverlaps() {
        let d = drawing
        let bounds = CGRect(origin: .zero, size: size)
        for block in d.blocks {
            #expect(bounds.insetBy(dx: -0.001, dy: -0.001).contains(block.rect), "\(block.title)")
        }
        let blocks = leaves(d)
        #expect(blocks.count > 40)
        for i in blocks.indices {
            for j in blocks.indices where j > i {
                let shared = blocks[i].rect.intersection(blocks[j].rect)
                #expect(shared.isNull || shared.width * shared.height < 0.001, "\(blocks[i].title) / \(blocks[j].title)")
            }
        }
        // Every block sits inside the well of its top-level folder.
        for block in blocks where block.path.count > 1 {
            let well = wells(d).first { $0.path == [block.path[0]] }
            #expect(well?.rect.contains(block.rect) == true, "\(block.title)")
        }
    }

    @Test func blockAreasFollowSizes() throws {
        let d = drawing
        func block(_ title: String) throws -> DiskMapBlock { try #require(leaves(d).first { $0.title == title }) }
        let pictures = try block("Pictures")
        let music = try block("Music")
        // 38.2 GB against 14.6 GB, less the gaps around each block.
        let ratio = (pictures.rect.width * pictures.rect.height) / (music.rect.width * music.rect.height)
        #expect(abs(ratio - 38.2 / 14.6) < 0.25)
    }

    @Test func aClickFindsTheBlockUnderIt() throws {
        let d = drawing
        let library = home + "/Library", developer = home + "/Library/Developer"
        let block = try #require(leaves(d).first { $0.title == "Old simulators" })
        #expect(block.path.count == 3)
        #expect(Array(block.path.prefix(2)) == [library, developer])
        #expect(d.hit(CGPoint(x: block.rect.midX, y: block.rect.midY)) == block.path)

        // The header strip of a well means the folder itself.
        let well = try #require(wells(d).first { $0.title == "Library" })
        #expect(d.hit(CGPoint(x: well.rect.midX, y: well.rect.minY + 8)) == [library])
        // Outside the map there is nothing.
        #expect(d.hit(CGPoint(x: -5, y: -5)) == nil)
    }

    @Test func theSelectedFolderHasAnOutlineAroundAllOfIt() throws {
        let d = drawing
        let outline = d.outline(of: DiskMapReport.demoSelection(developer: true))
        #expect(outline.count == 1)
        let area = try #require(outline.first)
        let inside = leaves(d).filter { Array($0.path.prefix(2)) == DiskMapReport.demoSelection(developer: true) }
        #expect(inside.count == 5)
        for block in inside { #expect(area.rect.contains(block.rect)) }
        #expect(d.outline(of: []).isEmpty)
        #expect(d.outline(of: ["nowhere"]).isEmpty)
    }

    @Test func aFolderInOneStateIsNeverDivided() {
        var folder = DiskMapNode(id: "/h", name: "h", path: "/h")
        var kept = DiskMapNode(id: "/h/docs", name: "docs", path: "/h/docs")
        kept.children = [
            DiskMapNode(id: "/h/docs/a", name: "a", path: "/h/docs/a", kind: .file, bytes: 60, state: .keep),
            DiskMapNode(id: "/h/docs/b", name: "b", path: "/h/docs/b", kind: .file, bytes: 40, state: .keep),
        ]
        kept.add(100, .keep)
        folder.children = [kept]
        folder.add(100, .keep)
        let d = DiskMapLayout.drawing(of: folder, in: CGSize(width: 200, height: 100))
        #expect(d.blocks.count == 1)
        #expect(d.blocks.first?.look == .leaf(.keep))
        #expect(d.blocks.first?.title == "docs")
        #expect(d.blocks.first?.path == ["/h/docs"])
    }

    @Test func aFolderThatIsNotListedYetShowsItsStates() {
        var folder = DiskMapNode(id: "/h", name: "h", path: "/h")
        var project = DiskMapNode(id: "/h/app", name: "app", path: "/h/app", childrenLoaded: false)
        project.add(60, .keep)
        project.add(40, .safe)
        folder.children = [project]
        folder.add(60, .keep)
        folder.add(40, .safe)
        let d = DiskMapLayout.drawing(of: folder, in: CGSize(width: 300, height: 200))
        // One well, divided into what stays and what can go. Both shares mean the folder.
        #expect(wells(d).count == 1)
        let shares = leaves(d)
        #expect(Set(shares.map(\.look)) == [.leaf(.keep), .leaf(.safe)])
        #expect(shares.allSatisfy { $0.path == ["/h/app"] })
        let keep = shares.first { $0.look == .leaf(.keep) }, safe = shares.first { $0.look == .leaf(.safe) }
        let ratio = ((keep?.rect.width ?? 0) * (keep?.rect.height ?? 0)) / ((safe?.rect.width ?? 1) * (safe?.rect.height ?? 1))
        #expect(abs(ratio - 1.5) < 0.2)
    }

    @Test func anEmptyFolderDrawsNothing() {
        let empty = DiskMapNode(id: "/h", name: "h", path: "/h")
        #expect(DiskMapLayout.drawing(of: empty, in: size).blocks.isEmpty)
        #expect(DiskMapLayout.drawing(of: DiskMapReport.demo(developer: true).root, in: .zero).blocks.isEmpty)
    }

    @Test func theBarUnderARowSplitsItsLengthByState() {
        let widths = DiskMapStateBar.widths([60, 30, 10], total: 104, gap: 2, least: 2)
        #expect(widths.count == 3)
        #expect(abs(widths.reduce(0, +) - 100) < 0.001)
        #expect(abs(widths[0] - 60) < 0.001)
        // A sliver still shows.
        let sliver = DiskMapStateBar.widths([1000, 1], total: 52, gap: 2, least: 2)
        #expect(sliver[1] == 2)
        #expect(abs(sliver.reduce(0, +) - 50) < 0.001)
        #expect(DiskMapStateBar.widths([], total: 50, gap: 2, least: 2).isEmpty)
    }
}
