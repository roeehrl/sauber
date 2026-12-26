import Darwin
import Foundation

/// What a launchd property list says: what to run and when.
public struct LaunchdJob: Sendable, Equatable {
    public enum KeepAlive: Sendable, Equatable {
        case no
        /// Restarted whenever it stops.
        case always
        /// Restarted only after it fails.
        case afterFailure
        /// Kept running while some other condition holds.
        case conditional
    }

    /// One entry of StartCalendarInterval. A missing part means "every".
    public struct CalendarTime: Sendable, Equatable {
        public var minute: Int?
        public var hour: Int?
        public var day: Int?
        public var weekday: Int?
        public var month: Int?

        public init(minute: Int? = nil, hour: Int? = nil, day: Int? = nil, weekday: Int? = nil, month: Int? = nil) {
            self.minute = minute
            self.hour = hour
            self.day = day
            self.weekday = weekday
            self.month = month
        }
    }

    public var label: String
    /// The program as the file names it: a full path, or a name launchd looks up.
    public var program: String?
    /// The arguments after the program.
    public var arguments: [String]
    /// A program given relative to the app the property list is bundled in.
    public var bundleProgram: String?
    /// The file's own "Disabled" key. launchd's own record overrides it.
    public var disabled: Bool
    public var runAtLoad: Bool
    public var keepAlive: KeepAlive
    /// Seconds between runs.
    public var startInterval: Int?
    public var calendar: [CalendarTime]
    /// Starts when a file or a folder changes.
    public var watchesPaths: Bool
    /// Starts when another program asks for one of its services.
    public var onDemand: Bool
    public var associatedBundleIDs: [String]

    public init(
        label: String, program: String? = nil, arguments: [String] = [], bundleProgram: String? = nil,
        disabled: Bool = false, runAtLoad: Bool = false, keepAlive: KeepAlive = .no, startInterval: Int? = nil,
        calendar: [CalendarTime] = [], watchesPaths: Bool = false, onDemand: Bool = false,
        associatedBundleIDs: [String] = []
    ) {
        self.label = label
        self.program = program
        self.arguments = arguments
        self.bundleProgram = bundleProgram
        self.disabled = disabled
        self.runAtLoad = runAtLoad
        self.keepAlive = keepAlive
        self.startInterval = startInterval
        self.calendar = calendar
        self.watchesPaths = watchesPaths
        self.onDemand = onDemand
        self.associatedBundleIDs = associatedBundleIDs
    }

    /// Runs again and again by the clock.
    public var hasTimer: Bool { startInterval != nil || !calendar.isEmpty }

    // MARK: - Reading

    public enum ReadResult: Sendable, Equatable {
        case job(LaunchdJob)
        /// The file is there but this account may not open it.
        case unreadable
        /// Not a launchd job: empty, damaged, or without a program.
        case notAJob
    }

    /// Property lists are small. Anything bigger than this is not one.
    static let largestFile = 1_048_576

    /// Reads a launchd property list. Never changes it.
    public static func read(_ url: URL) -> ReadResult {
        // Only ordinary files are opened: a pipe with a ".plist" name would never answer.
        var st = stat()
        guard stat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return .notAJob }
        guard let handle = FileHandle(forReadingAtPath: url.path) else { return .unreadable }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: largestFile + 1), data.count <= largestFile else { return .notAJob }
        return parse(data, fallbackLabel: url.deletingPathExtension().lastPathComponent)
    }

    /// The same, from the bytes of a property list (XML or binary).
    public static func parse(_ data: Data, fallbackLabel: String) -> ReadResult {
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = object as? [String: Any]
        else { return .notAJob }

        let all = (dict["ProgramArguments"] as? [Any])?.compactMap { $0 as? String } ?? []
        let bundleProgram = (dict["BundleProgram"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let program = (dict["Program"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? all.first
        guard program != nil || bundleProgram != nil else { return .notAJob }

        var keepAlive = KeepAlive.no
        if let flag = dict["KeepAlive"] as? Bool {
            keepAlive = flag ? .always : .no
        } else if let conditions = dict["KeepAlive"] as? [String: Any], !conditions.isEmpty {
            let onlyAfterFailure = conditions.count == 1 && (conditions["SuccessfulExit"] as? Bool) == false
            let onlyAfterCrash = conditions.count == 1 && (conditions["Crashed"] as? Bool) == true
            keepAlive = onlyAfterFailure || onlyAfterCrash ? .afterFailure : .conditional
        }

        var calendar: [CalendarTime] = []
        func time(_ d: [String: Any]) -> CalendarTime {
            CalendarTime(
                minute: int(d["Minute"]), hour: int(d["Hour"]), day: int(d["Day"]),
                weekday: int(d["Weekday"]), month: int(d["Month"]))
        }
        if let one = dict["StartCalendarInterval"] as? [String: Any] {
            calendar = [time(one)]
        } else if let many = dict["StartCalendarInterval"] as? [Any] {
            calendar = many.compactMap { $0 as? [String: Any] }.map(time)
        }

        let label = (dict["Label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackLabel
        let interval = int(dict["StartInterval"]).flatMap { $0 > 0 ? $0 : nil }
        return .job(LaunchdJob(
            label: label,
            program: program,
            arguments: Array(all.dropFirst()),
            bundleProgram: bundleProgram,
            disabled: (dict["Disabled"] as? Bool) ?? false,
            runAtLoad: (dict["RunAtLoad"] as? Bool) ?? false,
            keepAlive: keepAlive,
            startInterval: interval,
            calendar: calendar,
            watchesPaths: nonEmpty(dict["WatchPaths"]) || nonEmpty(dict["QueueDirectories"]),
            onDemand: nonEmpty(dict["MachServices"]) || nonEmpty(dict["Sockets"]),
            associatedBundleIDs: strings(dict["AssociatedBundleIdentifiers"])))
    }

    private static func int(_ value: Any?) -> Int? {
        if let n = value as? Int { return n }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    private static func nonEmpty(_ value: Any?) -> Bool {
        if let a = value as? [Any] { return !a.isEmpty }
        if let d = value as? [String: Any] { return !d.isEmpty }
        return false
    }

    private static func strings(_ value: Any?) -> [String] {
        if let one = value as? String { return [one] }
        return (value as? [Any])?.compactMap { $0 as? String } ?? []
    }

    // MARK: - "When" in plain words

    /// When the job runs: "Every 30 minutes", "At login, and kept running".
    public func when(kind: StartupKind) -> String {
        let daemon = kind == .launchDaemon
        var parts: [String] = []

        switch keepAlive {
        case .always: parts.append(daemon ? L("At startup, and kept running") : L("At login, and kept running"))
        case .afterFailure: parts.append(daemon ? L("At startup, and restarted if it fails") : L("At login, and restarted if it fails"))
        case .conditional:
            parts.append(daemon ? L("At startup, and kept running while it is needed") : L("At login, and kept running while it is needed"))
        case .no:
            if runAtLoad { parts.append(daemon ? L("At startup") : L("At login")) }
        }
        if let startInterval { parts.append(Self.every(startInterval)) }
        if let first = calendar.first {
            let more = calendar.count - 1
            parts.append(more > 0 ? L("\(Self.describe(first)) and \(more) more times") : Self.describe(first))
        }
        if watchesPaths { parts.append(L("When a watched file changes")) }
        guard var text = parts.first else {
            return onDemand ? L("When another program asks for it") : L("Only when it is started by hand")
        }

        // "At startup, then every 2 minutes": the first part keeps its capital, the rest lose theirs.
        for (i, part) in parts.enumerated().dropFirst() {
            let next = part.prefix(1).lowercased() + part.dropFirst()
            text = i == 1 ? L("\(text), then \(next)") : L("\(text) and \(next)")
        }
        return text
    }

    /// "Every 30 minutes", "Every hour", "Every 45 seconds".
    public static func every(_ seconds: Int) -> String {
        if seconds % 86_400 == 0 { return L("Every \(seconds / 86_400) days") }
        if seconds % 3600 == 0 { return L("Every \(seconds / 3600) hours") }
        if seconds % 60 == 0 { return L("Every \(seconds / 60) minutes") }
        if seconds < 120 { return L("Every \(seconds) seconds") }
        return L("About every \(Int((Double(seconds) / 60).rounded())) minutes")
    }

    private static let weekdays = [
        L("Sundays"), L("Mondays"), L("Tuesdays"), L("Wednesdays"), L("Thursdays"), L("Fridays"), L("Saturdays"),
    ]
    private static let months = [
        L("Jan"), L("Feb"), L("Mar"), L("Apr"), L("May"), L("Jun"), L("Jul"), L("Aug"), L("Sep"), L("Oct"), L("Nov"), L("Dec"),
    ]

    /// "Daily at 09:00", "Sundays at 10:00", "Monthly on day 1 at 03:00".
    public static func describe(_ t: CalendarTime) -> String {
        let clock: String? = t.hour.map { String(format: "%02d:%02d", $0, t.minute ?? 0) }
        /// The days it runs on, with the time of day after them.
        func timed(_ days: String) -> String {
            if let clock { return L("\(days) at \(clock)") }
            if let minute = t.minute { return L("\(days) at \(minute) past each hour") }
            return days
        }
        if let weekday = t.weekday {
            return timed(weekdays[((weekday % 7) + 7) % 7])
        }
        if let day = t.day {
            if let month = t.month, (1...12).contains(month) { return timed(L("Yearly on \(day) \(months[month - 1])")) }
            return timed(L("Monthly on day \(day)"))
        }
        if let month = t.month, (1...12).contains(month) { return timed(L("Daily in \(months[month - 1])")) }
        if let clock { return L("Daily at \(clock)") }
        if let minute = t.minute { return L("Every hour at \(minute) past") }
        return L("Every minute")
    }
}
