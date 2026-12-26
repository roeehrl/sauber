import Foundation

/// Dates in the user's language, in the places where Sauber writes them itself. Every date
/// on a screen goes through here, so that all of them read alike.
public enum LocalDate {
    /// A formatter for a pattern such as "d MMM". English keeps the pattern as it is
    /// written. Another language takes its own order and spelling for the same parts, so
    /// that "23 Dec" reads "12月23日" in Japanese.
    ///
    /// With a calendar, the formatter counts days and months in it and in its time zone.
    /// Without one it uses the calendar of the language and the Mac's time zone.
    public static func formatter(_ pattern: String, calendar: Calendar? = nil) -> DateFormatter {
        let f = DateFormatter()
        if Localization.language == "en" {
            f.locale = Locale(identifier: "en_GB")
            f.dateFormat = pattern
        } else {
            f.locale = Localization.chosen.locale
            f.setLocalizedDateFormatFromTemplate(pattern.replacingOccurrences(of: " ", with: ""))
        }
        // After the locale, which would otherwise put its own calendar back.
        if let calendar {
            f.calendar = calendar
            f.timeZone = calendar.timeZone
        }
        return f
    }

    /// `date` written in `pattern`: "23 Dec" for "d MMM".
    public static func string(_ date: Date, _ pattern: String, calendar: Calendar? = nil) -> String {
        formatter(pattern, calendar: calendar).string(from: date)
    }
}
