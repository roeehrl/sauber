import Foundation

/// The words and dates the Startup Items screen and the command line show.
public enum StartupText {
    /// The note of a scan that could not read the list of login items. The screen knows
    /// the note by this, whatever language it is written in.
    public static let loginItemsUnread = L("Login items could not be read without the helper tool.")

    // MARK: - Dates

    /// The "Added" column: "12 Dec" in the year of the scan, "Mar 2025" before it.
    public static func added(_ date: Date?, now: Date) -> String {
        guard let date else { return L("Unknown") }
        let cal = Calendar.current
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: now)
        return format(date, sameYear ? "d MMM" : "MMM yyyy")
    }

    /// The "Added" line of the inspector: "12 Dec 2026".
    public static func addedInFull(_ date: Date?) -> String {
        guard let date else { return L("Unknown") }
        return format(date, "d MMM yyyy")
    }

    /// How long ago, in words, for "Sauber's read": "today", "two weeks ago", "a year ago".
    public static func age(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        guard days >= 0 else { return nil }
        switch days {
        case 0: return L("today")
        case 1: return L("yesterday")
        case 2...6: return daysAgo[days - 2]
        case 7...27: return weeksAgo[days / 7 - 1]
        case 28...364: return monthsAgo[max(days / 30, 1) - 1]
        default:
            let years = days / 365
            return years <= yearsAgo.count ? yearsAgo[years - 1] : L("\(years) years ago")
        }
    }

    // Small numbers are written as words, and every language forms "two weeks ago" in its
    // own way, so each one is a text of its own.
    private static let daysAgo = [L("two days ago"), L("three days ago"), L("four days ago"), L("five days ago"), L("six days ago")]
    private static let weeksAgo = [L("a week ago"), L("two weeks ago"), L("three weeks ago")]
    private static let monthsAgo = [
        L("a month ago"), L("two months ago"), L("three months ago"), L("four months ago"), L("five months ago"),
        L("six months ago"), L("seven months ago"), L("eight months ago"), L("nine months ago"), L("ten months ago"),
        L("eleven months ago"), L("twelve months ago"),
    ]
    private static let yearsAgo = [
        L("a year ago"), L("two years ago"), L("three years ago"), L("four years ago"), L("five years ago"),
        L("six years ago"), L("seven years ago"), L("eight years ago"), L("nine years ago"), L("ten years ago"),
        L("eleven years ago"), L("twelve years ago"),
    ]

    /// "just now", "14 minutes ago", "3 hours ago", "2 days ago".
    public static func ago(_ date: Date, now: Date) -> String {
        let s = max(now.timeIntervalSince(date), 0)
        if s < 60 { return L("just now") }
        if s < 3600 { return L("\(Int(s / 60)) minutes ago") }
        if s < 86_400 { return L("\(Int(s / 3600)) hours ago") }
        return L("\(Int(s / 86_400)) days ago")
    }

    /// How an item last ended: "0", "0, 14 minutes ago", "Stopped by signal 15". Nil when
    /// launchd has nothing to say about it.
    public static func lastExit(_ item: StartupItem, now: Date) -> String? {
        guard let exit = item.lastExit else { return nil }
        let code = exit.code < 0 ? L("Stopped by signal \(-exit.code)") : String(exit.code)
        guard let date = exit.date else { return code }
        return "\(code), \(ago(date, now: now))"
    }

    /// The last line of the inspector's facts: "Status · Running now" for a job that is
    /// running, otherwise "Last exit · 0, 14 minutes ago". Nil when neither is known.
    public static func state(_ item: StartupItem, now: Date) -> (label: String, value: String)? {
        if item.isRunning, item.kind != .loginItem { return (L("Status"), L("Running now")) }
        return lastExit(item, now: now).map { (L("Last exit"), $0) }
    }

    private static func format(_ date: Date, _ pattern: String) -> String {
        LocalDate.string(date, pattern)
    }

    // MARK: - Paths and commands

    /// A path with the home folder written as "~".
    public static func tilde(_ path: String, home: String) -> String {
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// The same for a path that sits inside a longer argument, such as a quoted path in a
    /// shell command: "exec '/Users/you/bin/tool'" → "exec '~/bin/tool'". Only a home folder
    /// that starts a path is shortened, not one in the middle of another path.
    static func tildeInside(_ text: String, home: String) -> String {
        guard !home.isEmpty, home != "/", text.contains(home) else { return text }
        let pattern = "(^|[^A-Za-z0-9_./~-])" + NSRegularExpression.escapedPattern(for: home) + "(?=/|$|[^A-Za-z0-9_.-])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return tilde(text, home: home) }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1~")
    }

    /// The command an item runs, as one line: "/bin/zsh ~/bin/backup-sync.sh".
    public static func command(program: String?, arguments: [String], home: String) -> String {
        guard let program else { return "" }
        let line = ([program] + arguments).map { tildeInside($0, home: home) }.joined(separator: " ")
        return line.count > 240 ? String(line.prefix(239)) + "…" : line
    }

    // MARK: - Names

    /// First parts of a label that say nothing about what the job is.
    private static let domains: Set<String> = [
        "com", "org", "net", "io", "dev", "app", "co", "me", "us", "uk", "de", "eu", "ai", "sh", "local", "homebrew",
    ]
    /// Last parts of a label that say nothing either.
    private static let generic: Set<String> = [
        "app", "agent", "daemon", "helper", "service", "launcher", "plist", "xpcservice", "job", "startup",
    ]

    /// A name out of a launchd label, for a job with no app to take a name from.
    ///
    ///     "local.backup-sync" → "backup-sync"
    ///     "com.fieldnotes.app" → "fieldnotes"
    ///     "io.github.someone.tool.serve" → "tool serve"
    public static func name(fromLabel label: String) -> String {
        var parts = label.split(separator: ".").map(String.init)
        guard parts.count > 1 else { return label }
        if let first = parts.first, domains.contains(first.lowercased()) { parts.removeFirst() }
        let organisation = parts.first ?? label
        if parts.count > 2, parts[0].lowercased() == "github" {
            // "io.github.<user>.<project>": the project is the name, the user is not part of it.
            parts.removeFirst(2)
        } else if parts.count > 1 {
            parts.removeFirst()
        }
        while parts.count > 1, let last = parts.last, generic.contains(last.lowercased()) { parts.removeLast() }
        if parts.count == 1, generic.contains(parts[0].lowercased()) { return organisation }
        // "harbor.harbord" says the same thing twice.
        var kept: [String] = []
        for (i, part) in parts.enumerated() {
            if i + 1 < parts.count, parts[i + 1].lowercased().hasPrefix(part.lowercased()) { continue }
            kept.append(part)
        }
        return kept.joined(separator: " ")
    }

    /// Two letters that stand in for an icon: the initials of the first two words, or the
    /// first two letters of a single word. "Star Printer Helper" → "Sp", "Stats" → "St",
    /// "postgresql@17" → "po".
    public static func monogram(_ name: String) -> String {
        var words: [String] = []
        var current = ""
        var previous: Character?
        for ch in name {
            let isWordCharacter = ch.isLetter || ch.isNumber
            // A capital after a small letter starts a new word: "WhatsApp" is "Whats" and "App".
            let camelBreak = ch.isUppercase && (previous?.isLowercase ?? false)
            if !isWordCharacter || camelBreak {
                if !current.isEmpty { words.append(current) }
                current = ""
            }
            if isWordCharacter { current.append(ch) }
            previous = ch
        }
        if !current.isEmpty { words.append(current) }
        guard let first = words.first, let initial = first.first else { return "?" }
        if words.count > 1, let second = words[1].first, second.isLetter {
            return String(initial) + String(second).lowercased()
        }
        return String(first.prefix(2))
    }

    /// Which of the four neutral fills an item's stand-in icon gets. The same for the same
    /// item on every run.
    public static func tone(_ id: String) -> Int {
        Int(id.unicodeScalars.reduce(UInt32(0)) { ($0 &* 31) &+ $1.value } % 4)
    }
}
