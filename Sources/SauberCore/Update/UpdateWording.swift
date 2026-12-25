import Foundation

/// The dates and sentences of the Updates pane, in one place so they read the same
/// everywhere: "today at 09:41", "23 Dec", "Released 23 Dec · 18 MB".
public enum UpdateWording {
    /// "today at 09:41", "yesterday at 18:02", "3 Mar at 09:41", "3 Mar 2025 at 09:41".
    public static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = format(date, "HH:mm", calendar)
        if calendar.isDate(date, inSameDayAs: now) { return "today at \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday at \(time)"
        }
        return "\(day(date, now: now, calendar: calendar)) at \(time)"
    }

    /// "23 Dec", or "23 Dec 2025" when it is not this year.
    public static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return format(date, sameYear ? "d MMM" : "d MMM yyyy", calendar)
    }

    /// "Last checked today at 09:41", or "Not checked yet".
    public static func lastChecked(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "Not checked yet" }
        return "Last checked \(when(date, now: now, calendar: calendar))"
    }

    /// "Released 23 Dec · 18 MB". Either half is left out when the release does not say.
    public static func released(_ release: Release, units: ByteUnits = .decimal, now: Date = Date(), calendar: Calendar = .current) -> String {
        var parts: [String] = []
        if let date = release.publishedAt { parts.append("Released \(day(date, now: now, calendar: calendar))") }
        if let image = release.diskImage, image.bytes > 0 { parts.append(ByteFormat.string(image.bytes, units: units)) }
        return parts.joined(separator: " · ")
    }

    /// "This is the newest version. Updated today at 09:44 from 1.4.2."
    public static func updated(_ done: InstalledUpdate, now: Date = Date(), calendar: Calendar = .current) -> String {
        "This is the newest version. Updated \(when(done.date, now: now, calendar: calendar)) from \(done.from)."
    }

    /// "Today at 09:44": `when`, starting a line.
    public static func capitalised(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func format(_ date: Date, _ pattern: String, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = pattern
        return f.string(from: date)
    }
}
