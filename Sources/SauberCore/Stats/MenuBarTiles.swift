import Foundation

/// The small tile map in the menu bar. The main window draws one tile per gigabyte; the
/// popover has room for about two hundred tiles, so one tile stands for more.
public enum MenuBarTiles {
    /// Rows of tiles in the popover.
    public static let rows = 7
    /// The most columns that still read as tiles at the popover's width.
    public static let mostColumns = 36
    /// The sizes one tile may stand for, in gigabytes.
    public static let steps = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000]

    static func gigabyte(_ units: ByteUnits) -> Double {
        units == .decimal ? 1_000_000_000 : 1_073_741_824
    }

    /// How many gigabytes one tile stands for on a disk of this size: the smallest step
    /// that fits the disk into the popover. A 1 TB disk gives 5.
    public static func gigabytesPerTile(totalBytes: Int64, units: ByteUnits = .decimal) -> Int {
        let gb = Double(max(totalBytes, 0)) / gigabyte(units)
        let most = Double(rows * mostColumns)
        return steps.first { (gb / Double($0)).rounded() <= most } ?? steps[steps.count - 1]
    }

    /// The number of tiles the whole disk takes. At least one.
    public static func tiles(totalBytes: Int64, units: ByteUnits = .decimal) -> Int {
        let step = Double(gigabytesPerTile(totalBytes: totalBytes, units: units))
        let gb = Double(max(totalBytes, 0)) / gigabyte(units)
        return max(Int((gb / step).rounded()), 1)
    }

    /// The columns those tiles fill, seven to a column.
    public static func columns(totalBytes: Int64, units: ByteUnits = .decimal) -> Int {
        max((tiles(totalBytes: totalBytes, units: units) + rows - 1) / rows, 1)
    }
}
