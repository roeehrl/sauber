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
    /// One request for everything the scanned sections select without being asked.
    public var cleanRequests: [CleanRequest]

    public init(result: ScanResult, cleanRequests: [CleanRequest] = []) {
        self.result = result
        self.cleanRequests = cleanRequests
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
    public static func run(
        context: AppContext, sections: [SectionID] = scanned,
        progress: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> ScanOutcome {
        let started = Date()
        let found = await withTaskGroup(of: (SectionID, SectionSummary, [CleanRequest])?.self) { group in
            for section in sections {
                group.addTask {
                    guard let (summary, requests) = await scan(section, context: context, progress: progress) else { return nil }
                    return (section, summary, requests)
                }
            }
            var parts: [SectionID: (SectionSummary, [CleanRequest])] = [:]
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
        return ScanOutcome(result: result, cleanRequests: ordered.flatMap(\.1))
    }

    private static func scan(
        _ section: SectionID, context: AppContext, progress: @escaping @Sendable (String) -> Void
    ) async -> (SectionSummary, [CleanRequest])? {
        switch section {
        case .systemJunk:
            let report = await SystemJunkScanner(context: context).scan(progress: progress)
            return (SectionSummary(report), report.defaultCleanRequests())
        case .developer:
            let report = await DeveloperScanner(context: context).scan(progress: progress)
            return (SectionSummary(report), report.defaultCleanRequests())
        case .largeFiles:
            return (SectionSummary(await LargeFilesScanner(context: context).scan(progress: progress)), [])
        case .applications:
            return (SectionSummary(await ApplicationsScanner(context: context).scan(progress: progress)), [])
        case .startup:
            return (SectionSummary(await StartupScanner(context: context).scan(progress: progress)), [])
        case .protection:
            return (SectionSummary(await ProtectionScanner(context: context).scan(progress: progress)), [])
        case .overview, .duplicates, .maintenance, .diskMap:
            return nil
        }
    }
}
