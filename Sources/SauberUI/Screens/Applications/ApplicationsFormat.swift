import Foundation
import SauberCore

/// How the Applications screen writes dates and sizes.
nonisolated enum AppsFormat {
    /// When an app was last opened, counted from the scan: "Today", "Yesterday",
    /// "3 weeks ago", "14 months ago", or "Never".
    static func lastOpened(_ date: Date?, now: Date, calendar: Calendar = .current) -> String {
        guard let date else { return L("Never") }
        return ago(date, now: now, calendar: calendar)
    }

    /// "Today", "Yesterday", "5 days ago", "3 weeks ago", "2 months ago", "3 years ago".
    static func ago(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let from = calendar.startOfDay(for: date), to = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        if days <= 0 { return L("Today") }
        if days == 1 { return L("Yesterday") }
        if days < 14 { return L("\(days) days ago") }
        if days < 56 { return L("\(days / 7) weeks ago") }
        let months = max(calendar.dateComponents([.month], from: from, to: to).month ?? 0, 2)
        if months < 24 { return L("\(months) months ago") }
        return L("\(months / 12) years ago")
    }

    /// For the inspector: the day in words while it is recent, then "Oct 2025".
    static func monthAndYear(_ date: Date?, now: Date, never: String = L("Never"), calendar: Calendar = .current) -> String {
        guard let date else { return never }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days < 7 { return ago(date, now: now, calendar: calendar) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.calendar = calendar
        f.dateFormat = "MMM yyyy"
        return f.string(from: date)
    }

    /// The size column: gigabytes with one decimal in every row ("0.9 GB"), and
    /// megabytes below that, where "0.0 GB" would say nothing.
    static func columnSize(_ bytes: Int64, _ units: ByteUnits) -> String {
        let step: Double = units == .decimal ? 1000 : 1024
        let gb = Double(max(bytes, 0)) / (step * step * step)
        return gb >= 0.05 ? ByteFormat.gigabytes(bytes, units: units) + " GB" : ByteFormat.string(bytes, units: units)
    }

    /// "iMovie", "iMovie and GarageBand", "iMovie, GarageBand and 2 more".
    static func names(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        case 2: L("\(names[0]) and \(names[1])")
        default: L("\(names[0]), \(names[1]) and \(names.count - 2) more")
        }
    }
}
