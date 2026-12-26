import Foundation
import Testing
@testable import SauberCore

@Suite struct TreemapTests {
    /// The sizes of the top-level folders of a developer's Mac, in gigabytes, largest first.
    private let home: [Double] = [251.6, 148.9, 61.8, 48.3, 41.7, 38.2, 26.4, 24.9, 16.2, 14.6, 12.3, 9.6, 8.4, 3.9]
    private let bounds = CGRect(x: 0, y: 0, width: 630, height: 564)

    private func area(_ r: CGRect) -> Double { Double(r.width) * Double(r.height) }

    @Test func areasAreInProportionToSizes() {
        let rects = Treemap.squarify(home, in: bounds)
        let total = home.reduce(0, +)
        #expect(rects.count == home.count)
        for (size, rect) in zip(home, rects) {
            let expected = size / total * area(bounds)
            #expect(abs(area(rect) - expected) < 0.01)
        }
        #expect(abs(rects.reduce(0) { $0 + area($1) } - area(bounds)) < 0.01)
    }

    @Test func everythingIsInsideTheBounds() {
        let offset = CGRect(x: 40, y: 25, width: 300, height: 180)
        for rect in Treemap.squarify(home, in: offset) {
            #expect(rect.minX >= offset.minX - 0.001)
            #expect(rect.minY >= offset.minY - 0.001)
            #expect(rect.maxX <= offset.maxX + 0.001)
            #expect(rect.maxY <= offset.maxY + 0.001)
        }
    }

    @Test func nothingOverlaps() {
        let rects = Treemap.squarify(home, in: bounds)
        for i in rects.indices {
            for j in rects.indices where j > i {
                let shared = rects[i].intersection(rects[j])
                // Neighbours share an edge, never an area.
                #expect(shared.isNull || area(shared) < 0.001)
            }
        }
    }

    @Test func rectanglesStayCloseToSquares() {
        let rects = Treemap.squarify(home, in: bounds)
        let ratios = rects.map { max($0.width / $0.height, $0.height / $0.width) }
        // The big blocks, which carry labels, are the ones that matter.
        for ratio in ratios.prefix(8) { #expect(ratio < 2.5) }
        #expect(ratios.allSatisfy { $0 < 5 })
        // Slicing the same sizes into one row of strips would be far worse.
        let total = home.reduce(0, +)
        let sliced = home.map { size -> Double in
            let width = size / total * Double(bounds.width)
            return max(width / Double(bounds.height), Double(bounds.height) / width)
        }
        #expect(ratios.map { Double($0) }.reduce(0, +) < sliced.reduce(0, +) / 4)
    }

    /// The example from the paper by Bruls, Huizing and van Wijk: seven sizes in a 6 by 4
    /// rectangle. The first row is the two sixes on the left, one above the other.
    @Test func thePaperExample() {
        let rects = Treemap.squarify([6, 6, 4, 3, 2, 2, 1], in: CGRect(x: 0, y: 0, width: 6, height: 4))
        func close(_ r: CGRect, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
            abs(Double(r.minX) - x) < 1e-9 && abs(Double(r.minY) - y) < 1e-9
                && abs(Double(r.width) - w) < 1e-9 && abs(Double(r.height) - h) < 1e-9
        }
        #expect(close(rects[0], 0, 0, 3, 2))
        #expect(close(rects[1], 0, 2, 3, 2))
        // What is left is 3 wide and 4 high, so the next row runs along the top: 4 and 3.
        #expect(close(rects[2], 3, 0, 12.0 / 7, 7.0 / 3))
        #expect(close(rects[3], 3 + 12.0 / 7, 0, 9.0 / 7, 7.0 / 3))
    }

    @Test func oneSizeFillsTheBounds() {
        let rects = Treemap.squarify([42], in: bounds)
        #expect(rects.count == 1)
        #expect(abs(rects[0].minX - bounds.minX) < 1e-6 && abs(rects[0].minY - bounds.minY) < 1e-6)
        #expect(abs(rects[0].width - bounds.width) < 1e-6 && abs(rects[0].height - bounds.height) < 1e-6)
    }

    @Test func sizesOfZeroGetNoRoom() {
        let rects = Treemap.squarify([10, 0, 5, -3], in: bounds)
        #expect(rects.count == 4)
        #expect(rects[1] == .zero)
        #expect(rects[3] == .zero)
        #expect(abs(area(rects[0]) + area(rects[2]) - area(bounds)) < 0.01)
        #expect(abs(area(rects[0]) - 2 * area(rects[2])) < 0.01)
    }

    @Test func nothingToLayOutIsNotAnError() {
        #expect(Treemap.squarify([], in: bounds).isEmpty)
        #expect(Treemap.squarify([0, 0], in: bounds) == [.zero, .zero])
        #expect(Treemap.squarify([1, 2], in: .zero) == [.zero, .zero])
    }
}
