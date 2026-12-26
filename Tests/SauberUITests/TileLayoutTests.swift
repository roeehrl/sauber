import Testing
@testable import SauberUI

@Suite struct TileLayoutTests {
    @Test func tilesAddUpToTheDisk() {
        // The disk in the mockups: keep, worth a look, safe to clear, free.
        let counts = TileLayout.tiles(for: [491.1, 125.5, 183.3, 194.8], total: 995)
        #expect(counts == [491, 126, 183, 195])
        #expect(counts.reduce(0, +) == 995)
    }

    @Test func aSmallPartStillGetsATile() {
        let counts = TileLayout.tiles(for: [900, 0.2, 0, 94.8], total: 995)
        #expect(counts[1] == 1)
        #expect(counts[2] == 0)
        #expect(counts.reduce(0, +) == 995)
    }
}
