import Testing
@testable import SauberUI

@Suite struct TileLayoutTests {
    @Test func tilesAddUpToTheDisk() {
        // Keep, worth a look, safe to clear, free.
        let counts = TileLayout.tiles(for: [491.1, 125.5, 183.3, 194.8], total: 995)
        #expect(counts == [491, 126, 183, 195])
        #expect(counts.reduce(0, +) == 995)
    }

    @Test func theMapIsAboutAsWideOnEveryMac() {
        #expect(TileLayout.gigabytesPerTile(totalGigabytes: 995) == 1)
        #expect(TileLayout.gigabytesPerTile(totalGigabytes: 494) == 0.5)
        for (disk, tile) in [(245.0, 0.25), (1995, 2), (3995, 4), (7995, 8)] {
            #expect(TileLayout.gigabytesPerTile(totalGigabytes: disk) == tile)
            #expect((700...1400).contains(disk / tile))
        }
    }

    @Test func aSmallPartStillGetsATile() {
        let counts = TileLayout.tiles(for: [900, 0.2, 0, 94.8], total: 995)
        #expect(counts[1] == 1)
        #expect(counts[2] == 0)
        #expect(counts.reduce(0, +) == 995)
    }

    @Test func clearedTilesEmptyOneAfterTheOther() {
        let count = 57
        #expect((0..<count).allSatisfy { TileLayout.emptied($0, of: count, at: 0) == 0 }, "all are still full")
        #expect((0..<count).allSatisfy { TileLayout.emptied($0, of: count, at: 1) == 1 }, "none is left half full")
        let halfway = (0..<count).map { TileLayout.emptied($0, of: count, at: 0.5) }
        #expect(halfway == halfway.sorted(by: >) && halfway.first == 1 && halfway.last == 0)
    }
}
