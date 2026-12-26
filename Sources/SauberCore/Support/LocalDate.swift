import Foundation

/// Dates in the user's language, in the few places where Sauber writes them itself.
enum LocalDate {
    /// A formatter for a pattern such as "d MMM". English keeps the pattern as it is
    /// written. Another language takes its own order and spelling for the same parts, so
    /// that "23 Dec" reads "12月23日" in Japanese.
    static func formatter(_ pattern: String, calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        if Localization.language == "en" {
            f.locale = Locale(identifier: "en_GB")
            f.dateFormat = pattern
        } else {
            f.locale = Localization.chosen.locale
            f.setLocalizedDateFormatFromTemplate(pattern)
        }
        return f
    }
}
