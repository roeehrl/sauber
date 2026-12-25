import Foundation

/// One section's part of a scan result: its sizes and its one line.
public struct SectionSummary: Sendable, Codable, Equatable {
    public var section: SectionID
    public var title: String
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public init(section: SectionID, title: String, totals: SectionTotals, headline: String, attention: Attention? = nil) {
        self.section = section
        self.title = title
        self.totals = totals
        self.headline = headline
        self.attention = attention
    }

    public init<Report: SectionReport>(_ report: Report) {
        self.init(
            section: Report.section, title: Report.section.title, totals: report.totals, headline: report.headline,
            attention: report.attention)
    }
}

/// What `sauber scan` found. This is what `--json` prints and what the weekly scan saves.
public struct ScanResult: Sendable, Codable, Equatable {
    /// The version of Sauber that scanned.
    public var version: String
    public var date: Date
    /// How long the scan took.
    public var seconds: Double
    public var volume: VolumeInfo
    public var sections: [SectionSummary]

    public init(version: String = AppInfo.version, date: Date, seconds: Double, volume: VolumeInfo, sections: [SectionSummary]) {
        self.version = version
        self.date = date
        self.seconds = seconds
        self.volume = volume
        self.sections = sections
    }

    /// Safe to clear: what the sections select without being asked.
    public var safeBytes: Int64 { cleaning.reduce(0) { $0 + $1.totals.safeBytes } }
    /// Worth a look: what they found and left unselected.
    public var reviewBytes: Int64 { cleaning.reduce(0) { $0 + $1.totals.reviewBytes } }

    /// The sections whose findings can be removed. The others only report.
    private var cleaning: [SectionSummary] {
        sections.filter { SectionScan.findsSpace.contains($0.section) }
    }

    public func summary(of section: SectionID) -> SectionSummary? {
        sections.first { $0.section == section }
    }

    // The two totals are written into the JSON too, so a script need not add them up.
    private enum CodingKeys: String, CodingKey {
        case version, date, seconds, volume, sections, safeBytes, reviewBytes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(String.self, forKey: .version)
        date = try c.decode(Date.self, forKey: .date)
        seconds = try c.decode(Double.self, forKey: .seconds)
        volume = try c.decode(VolumeInfo.self, forKey: .volume)
        sections = try c.decode([SectionSummary].self, forKey: .sections)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(date, forKey: .date)
        try c.encode(seconds, forKey: .seconds)
        try c.encode(volume, forKey: .volume)
        try c.encode(sections, forKey: .sections)
        try c.encode(safeBytes, forKey: .safeBytes)
        try c.encode(reviewBytes, forKey: .reviewBytes)
    }
}

/// A scan result together with what a clean would remove.
public struct ScanOutcome: Sendable {
    public var result: ScanResult
    /// One for each section that selected something without being asked. A section cleans
    /// itself, because it checks more right before it removes things than the engine can
    /// (a build that has started, an app opened since the scan).
    public var cleaners: [SectionCleaner]

    public init(result: ScanResult, cleaners: [SectionCleaner] = []) {
        self.result = result
        self.cleaners = cleaners
    }

    public var hasSomethingToClean: Bool { !cleaners.isEmpty }
}

/// Cleans what a section selected, or only says what that would free.
public struct SectionCleaner: Sendable {
    /// The title a clean has in the activity log unless it is given another.
    public static let defaultLogTitle = "Clean from the command line"

    private let clean: @Sendable (_ dryRun: Bool, _ logTitle: String) async -> CleanSummary

    public init(_ clean: @escaping @Sendable (_ dryRun: Bool, _ logTitle: String) async -> CleanSummary) {
        self.clean = clean
    }

    /// `logTitle` is what the activity log calls it, so a clean that the schedule did can be
    /// told from one the user asked for.
    public func callAsFunction(_ dryRun: Bool, logTitle: String = defaultLogTitle) async -> CleanSummary {
        await clean(dryRun, logTitle)
    }
}

/// Runs the sections' scanners side by side. Reads only.
public enum SectionScan {
    /// What `sauber scan` looks at, in the order it lists them.
    public static let scanned: [SectionID] = [.systemJunk, .developer, .largeFiles, .applications, .startup, .protection]
    /// What `sauber clean` cleans: the sections that select data which rebuilds itself.
    public static let cleaned: [SectionID] = [.systemJunk, .developer]
    /// The sections whose sizes count towards "safe to clear" and "worth a look".
    public static let findsSpace: Set<SectionID> = [.systemJunk, .developer, .largeFiles]

    /// Scans the given sections at the same time. Sections that have no scanner are left out.
    ///
    /// - `scheduled`: the weekly scan, which nobody watches.
    /// - `running`: lists the running programs right before a clean, or nil when it cannot.
    public static func run(
        context: AppContext, sections: [SectionID] = scanned, scheduled: Bool = false,
        running: @escaping @Sendable (SystemEnvironment) async -> [String]? = { await InUse.runningCommands($0) },
        progress: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> ScanOutcome {
        let started = Date()
        let found = await withTaskGroup(of: (SectionID, SectionSummary, SectionCleaner?)?.self) { group in
            for section in sections {
                group.addTask {
                    guard let (summary, cleaner) = await scan(
                        section, context: context, scheduled: scheduled, running: running, progress: progress) else { return nil }
                    return (section, summary, cleaner)
                }
            }
            var parts: [SectionID: (SectionSummary, SectionCleaner?)] = [:]
            for await part in group {
                if let part { parts[part.0] = (part.1, part.2) }
            }
            return parts
        }
        // The order asked for, not the order the scanners finished in.
        let ordered = sections.compactMap { found[$0] }
        // To the millisecond: more than that is noise in the JSON.
        let seconds = (Date().timeIntervalSince(started) * 1000).rounded() / 1000
        let result = ScanResult(
            date: context.env.now(), seconds: seconds,
            volume: VolumeInfo.startup(context.env), sections: ordered.map(\.0))
        return ScanOutcome(result: result, cleaners: ordered.compactMap(\.1))
    }

    private static func scan(
        _ section: SectionID, context: AppContext, scheduled: Bool,
        running: @escaping @Sendable (SystemEnvironment) async -> [String]?,
        progress: @escaping @Sendable (String) -> Void
    ) async -> (SectionSummary, SectionCleaner?)? {
        switch section {
        case .systemJunk:
            let scanner = SystemJunkScanner(context: context)
            let report = await scanner.scan(progress: progress)
            let rows = report.items.filter(\.selected)
            guard !rows.isEmpty else { return (SectionSummary(report), nil) }
            let cleaner = SectionCleaner { dryRun, logTitle in
                await cleanSystemJunk(
                    rows, scanner: scanner, context: context, running: running, dryRun: dryRun, logTitle: logTitle)
            }
            return (SectionSummary(report), cleaner)
        case .developer:
            let report = await DeveloperScanner(context: context).scan(progress: progress)
            let selection = report.defaultSelection()
            guard !report.selectedParts(selection).isEmpty else { return (SectionSummary(report), nil) }
            let cleaner = SectionCleaner { dryRun, logTitle in
                await cleanDeveloper(
                    report, selection: selection, context: context, running: running, dryRun: dryRun, logTitle: logTitle)
            }
            return (SectionSummary(report), cleaner)
        case .largeFiles:
            return (SectionSummary(await LargeFilesScanner(context: context).scan(progress: progress)), nil)
        case .applications:
            return (SectionSummary(await ApplicationsScanner(context: context).scan(progress: progress)), nil)
        case .startup:
            return (SectionSummary(await StartupScanner(context: context, isWatched: !scheduled).scan(progress: progress)), nil)
        case .protection:
            return (SectionSummary(await ProtectionScanner(context: context).scan(progress: progress)), nil)
        case .overview, .duplicates, .maintenance, .diskMap:
            return nil
        }
    }

    /// The same steps as the app's Clean button: ask again which apps are open, leave out
    /// what a running program uses, and let the helper clear the system's own folders.
    private static func cleanSystemJunk(
        _ rows: [SystemJunkItem], scanner: SystemJunkScanner, context: AppContext,
        running: @Sendable (SystemEnvironment) async -> [String]?, dryRun: Bool, logTitle: String
    ) async -> CleanSummary {
        let plan = await scanner.cleanRequests(for: rows)
        let (free, held) = InUse.check(
            plan.requests, running: await running(context.env), env: context.env)
        var summary = await context.engine.run(free, dryRun: dryRun, logTitle: logTitle)
        summary.outcomes += plan.held + held
        for row in rows where row.source == .helper {
            if Task.isCancelled { break }
            let outcome = await scanner.cleanSystemFolders(row, dryRun: dryRun)
            summary.freedBytes += outcome.freedBytes
            summary.removedItems += outcome.removedItems
            summary.outcomes.append(outcome)
        }
        return summary
    }

    /// The section's own cleaner, which looks at more than paths before it removes anything.
    /// It writes its entry in the log under the title the app uses, so it is handed a log in
    /// memory and the entry is passed on under `logTitle`.
    private static func cleanDeveloper(
        _ report: DeveloperReport, selection: [String: DeveloperSelection], context: AppContext,
        running: @escaping @Sendable (SystemEnvironment) async -> [String]?, dryRun: Bool, logTitle: String
    ) async -> CleanSummary {
        let env = context.env
        let entries = ActivityLog(directory: nil)
        let own = AppContext(
            env: env, paths: context.paths, settings: context.settings, log: entries, journal: context.journal,
            helper: context.helper, moveToTrash: context.engine.moveToTrash)
        let summary = await DeveloperCleaner(context: own, runningCommands: { await running(env) })
            .clean(report, selection: selection, dryRun: dryRun)
        for var entry in await entries.entries() {
            // Stopping the Gradle daemons has an entry of its own, which says so.
            if entry.title == "Clean Developer" { entry.title = logTitle }
            await context.log.record(entry)
        }
        return summary
    }
}
