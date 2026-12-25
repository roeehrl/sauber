import Foundation

/// How sizes are counted: 1000 bytes to a KB as Finder does, or 1024.
public enum ByteUnits: String, Codable, Sendable, CaseIterable {
    case decimal
    case binary
}

/// Sizes as Sauber shows them: "183.3 GB", "212 MB", "6.1 MB", "24 KB".
public enum ByteFormat {
    public static func string(_ bytes: Int64, units: ByteUnits = .decimal) -> String {
        let (value, unit) = parts(bytes, units: units)
        return "\(value) \(unit)"
    }

    /// The number and the unit apart, for screens that set them in different weights.
    public static func parts(_ bytes: Int64, units: ByteUnits = .decimal) -> (value: String, unit: String) {
        let step: Double = units == .decimal ? 1000 : 1024
        let b = Double(max(bytes, 0))
        let kb = b / step, mb = kb / step, gb = mb / step, tb = gb / step
        if tb >= 1 { return (number(tb, decimals: 2), "TB") }
        // Round first, so 999.96 MB reads as 1.0 GB and not as 1000 MB.
        if gb >= 0.9995 { return (number(gb, decimals: 1), "GB") }
        if mb >= 0.9995 { return (number(mb, decimals: mb < 9.95 ? 1 : 0), "MB") }
        if kb >= 1 { return (number(kb, decimals: 0), "KB") }
        return (bytes > 0 ? "1" : "0", "KB")
    }

    /// A size in gigabytes with one decimal, without the unit: "183.3".
    public static func gigabytes(_ bytes: Int64, units: ByteUnits = .decimal) -> String {
        let step: Double = units == .decimal ? 1000 : 1024
        return number(Double(max(bytes, 0)) / (step * step * step), decimals: 1)
    }

    /// Whole gigabytes, rounded, for the tile map (1 tile = 1 GB).
    public static func wholeGigabytes(_ bytes: Int64, units: ByteUnits = .decimal) -> Int {
        let step: Double = units == .decimal ? 1000 : 1024
        return Int((Double(max(bytes, 0)) / (step * step * step)).rounded())
    }

    public static func count(_ n: Int) -> String {
        formatter(decimals: 0).string(from: NSNumber(value: n)) ?? String(n)
    }

    static func number(_ v: Double, decimals: Int) -> String {
        formatter(decimals: decimals).string(from: NSNumber(value: v)) ?? String(v)
    }

    private static func formatter(decimals: Int) -> NumberFormatter {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = decimals
        f.maximumFractionDigits = decimals
        return f
    }
}

public extension Int64 {
    /// 1 GB as Finder counts it.
    static let gigabyte: Int64 = 1_000_000_000
    static let megabyte: Int64 = 1_000_000
    static let kilobyte: Int64 = 1_000
}
