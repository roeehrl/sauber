import Foundation

/// How sizes are counted: 1000 bytes to a KB as Finder does, or 1024.
public enum ByteUnits: String, Codable, Sendable, CaseIterable {
    case decimal
    case binary
}

/// Sizes as Sauber shows them: "183.3 GB", "212 MB", "6.1 MB", "24 KB".
///
/// The numbers take the decimal and grouping marks of the language Sauber runs in
/// ("183,3 GB" in German). The unit symbols are the same in every language.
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
        if tb >= 1 { return (number(tb, decimals: 2), unit(.tb)) }
        // Round first, so 999.96 MB reads as 1.0 GB and not as 1000 MB.
        if gb >= 0.9995 { return (number(gb, decimals: 1), unit(.gb)) }
        if mb >= 0.9995 { return (number(mb, decimals: mb < 9.95 ? 1 : 0), unit(.mb)) }
        if kb >= 1 { return (number(kb, decimals: 0), unit(.kb)) }
        return (bytes > 0 ? "1" : "0", unit(.kb))
    }

    /// A size in gigabytes with one decimal, without the unit: "183.3".
    public static func gigabytes(_ bytes: Int64, units: ByteUnits = .decimal) -> String {
        let step: Double = units == .decimal ? 1000 : 1024
        return number(Double(max(bytes, 0)) / (step * step * step), decimals: 1)
    }

    /// Whole gigabytes, rounded, for the tile map.
    public static func wholeGigabytes(_ bytes: Int64, units: ByteUnits = .decimal) -> Int {
        let step: Double = units == .decimal ? 1000 : 1024
        return Int((Double(max(bytes, 0)) / (step * step * step)).rounded())
    }

    /// The units sizes are shown in.
    public enum Unit: Sendable { case tb, gb, mb, kb }

    /// A unit as the language writes it: "GB", or "Go" in French and "ГБ" in Russian.
    public static func unit(_ unit: Unit) -> String {
        switch unit {
        case .tb: L("TB")
        case .gb: L("GB")
        case .mb: L("MB")
        case .kb: L("KB")
        }
    }

    public static func count(_ n: Int) -> String {
        formatter(decimals: 0).string(from: NSNumber(value: n)) ?? String(n)
    }

    /// A number with this many decimals, in the marks of the language: "6.1".
    public static func number(_ v: Double, decimals: Int) -> String {
        formatter(decimals: decimals).string(from: NSNumber(value: v)) ?? String(v)
    }

    /// A number this file wrote, without a decimal that is nought: "1.0" reads "1" and
    /// "2.5" stays as it is.
    public static func whole(_ value: String) -> String {
        let nought = (locale.decimalSeparator ?? ".") + "0"
        return value.hasSuffix(nought) ? String(value.dropLast(nought.count)) : value
    }

    /// Whose marks the numbers take. English keeps the ones Sauber has always written.
    private static var locale: Locale {
        Localization.language == "en" ? Locale(identifier: "en_US") : Localization.chosen.locale
    }

    private static func formatter(decimals: Int) -> NumberFormatter {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = locale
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
