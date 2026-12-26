import Foundation

/// Lays sizes out as rectangles whose areas are in proportion to them.
public enum Treemap {
    /// The squarified treemap of Bruls, Huizing and van Wijk: rows are filled along the
    /// shorter side of what is left, and a row is closed as soon as one more item would make
    /// its rectangles less square.
    ///
    /// The result has one rectangle per size, in the same order. Hand the sizes over largest
    /// first: that is what keeps the rectangles close to squares. A size of zero or less gets
    /// an empty rectangle.
    public static func squarify(_ sizes: [Double], in bounds: CGRect) -> [CGRect] {
        var out = [CGRect](repeating: .zero, count: sizes.count)
        let total = sizes.reduce(0) { $0 + max($1, 0) }
        guard total > 0, bounds.width > 0, bounds.height > 0 else { return out }

        // Every size as the area it gets.
        let scale = Double(bounds.width) * Double(bounds.height) / total
        let areas: [(index: Int, area: Double)] = sizes.enumerated().compactMap { i, size in
            size > 0 ? (i, size * scale) : nil
        }

        var x = Double(bounds.minX), y = Double(bounds.minY)
        var w = Double(bounds.width), h = Double(bounds.height)

        /// The worst width-to-height ratio in a row laid along a side of this length.
        func worst(_ row: ArraySlice<(index: Int, area: Double)>, _ side: Double) -> Double {
            var sum = 0.0, biggest = 0.0, smallest = Double.greatestFiniteMagnitude
            for item in row {
                sum += item.area
                biggest = max(biggest, item.area)
                smallest = min(smallest, item.area)
            }
            let s2 = sum * sum, side2 = side * side
            return max(side2 * biggest / s2, s2 / (side2 * smallest))
        }

        /// Puts a row down and takes its strip off what is left.
        func place(_ row: ArraySlice<(index: Int, area: Double)>) {
            let sum = row.reduce(0) { $0 + $1.area }
            if w >= h {
                // A column on the left, filled from the top.
                let columnWidth = sum / h
                var cy = y
                for item in row {
                    let height = item.area / columnWidth
                    out[item.index] = CGRect(x: x, y: cy, width: columnWidth, height: height)
                    cy += height
                }
                x += columnWidth
                w -= columnWidth
            } else {
                // A row along the top, filled from the left.
                let rowHeight = sum / w
                var cx = x
                for item in row {
                    let width = item.area / rowHeight
                    out[item.index] = CGRect(x: cx, y: y, width: width, height: rowHeight)
                    cx += width
                }
                y += rowHeight
                h -= rowHeight
            }
        }

        var start = 0, end = 0
        while end < areas.count {
            let side = min(w, h)
            if start == end || worst(areas[start...end], side) <= worst(areas[start..<end], side) {
                end += 1
            } else {
                place(areas[start..<end])
                start = end
            }
        }
        if start < end { place(areas[start..<end]) }
        return out
    }
}
