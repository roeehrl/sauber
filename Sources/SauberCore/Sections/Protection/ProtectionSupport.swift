import Foundation

/// Dates, durations and counts as the Protection screen words them.
public enum ProtectionFormat {
    /// "16 Dec", or "16 Dec 2025" when it is not this year.
    public static func day(_ date: Date, now: Date) -> String {
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = cal.component(.year, from: date) == cal.component(.year, from: now) ? "d MMM" : "d MMM yyyy"
        return f.string(from: date)
    }

    /// "today", "yesterday" or "on 16 Dec", to follow a verb: "last run today".
    public static func dayPhrase(_ date: Date, now: Date) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return L("today") }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: y) { return L("yesterday") }
        return L("on \(day(date, now: now))")
    }

    /// Whether `dayPhrase` says "today" or "yesterday" rather than a date.
    static func isRecent(_ date: Date, now: Date) -> Bool {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return true }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: y) { return true }
        return false
    }

    /// "today at 03:12", "yesterday at 03:12" or "on 16 Dec".
    public static func moment(_ date: Date, now: Date) -> String {
        let phrase = dayPhrase(date, now: now)
        return isRecent(date, now: now) ? L("\(phrase) at \(time(date))") : phrase
    }

    /// "03:12"
    public static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// "40 seconds", "11 minutes", "1 hour 5 minutes".
    public static func duration(_ seconds: Double) -> String {
        let s = max(Int(seconds.rounded()), 0)
        if s < 60 { return L("\(max(s, 1)) seconds") }
        let minutes = Int((Double(s) / 60).rounded())
        if minutes < 60 { return L("\(minutes) minutes") }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? L("\(hours) hours") : L("\(hours) hours") + " " + L("\(rest) minutes")
    }

    /// "1 app", "64 apps", "2,871 sites". English only: a noun put together like this cannot
    /// be translated, so text that is shown takes its count through `L("\(n) apps")` instead.
    public static func plural(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(ByteFormat.count(n)) \(n == 1 ? singular : (plural ?? singular + "s"))"
    }

    /// "Foo", "Foo and Bar", "Foo, Bar and 2 more".
    public static func list(_ names: [String], limit: Int = 2) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        if names.count <= limit { return L("\(names.dropLast().joined(separator: ", ")) and \(names[names.count - 1])") }
        return L("\(names.prefix(limit).joined(separator: ", ")) and \(names.count - limit) more")
    }
}

/// A small JSON file under the app's state folder that remembers one value between runs.
/// With no folder (the demo) nothing is read or written.
struct ProtectionStateFile<Value: Codable & Sendable>: Sendable {
    let url: URL?

    init(_ name: String, context: AppContext) {
        url = context.isDemo ? nil : context.paths.state.appendingPathComponent(name)
    }

    func read() -> Value? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(Value.self, from: data)
    }

    func write(_ value: Value) {
        guard let url else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? e.encode(value) { try? data.write(to: url, options: .atomic) }
    }
}
