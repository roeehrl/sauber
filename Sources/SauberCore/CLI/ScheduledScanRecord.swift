import Foundation

/// What the weekly scan tells the user, if it has something to tell.
public struct ScheduledNotice: Sendable, Codable, Equatable {
    public var title: String
    public var body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }

    /// Less than this is not worth interrupting anyone for.
    public static let worthMentioningBytes: Int64 = .gigabyte

    /// The notice for a scan, or nil when there is nothing to say. The most useful sentence
    /// becomes the title and the rest follows it.
    ///
    /// - `cleaned`: what was removed after the scan, when Settings asks for that.
    public static func compose(
        result: ScanResult, cleaned: CleanSummary? = nil, settings: SauberSettings
    ) -> ScheduledNotice? {
        func size(_ bytes: Int64) -> String { ByteFormat.string(bytes, units: settings.units) }
        // Moved to the Trash is not free yet.
        let toTrash = settings.cacheRemoval == .trash
        var sentences: [String] = []

        if let cleaned, !cleaned.dryRun, cleaned.freedBytes > 0 {
            sentences.append("Sauber cleared \(size(cleaned.freedBytes))")
            if toTrash { sentences.append("Files went to the Trash") }
        } else if result.safeBytes >= worthMentioningBytes {
            sentences.append("\(size(result.safeBytes)) is safe to clear")
        }

        // The scan saw the disk before the clean: add what the clean freed since.
        let free = result.volume.freeBytes + (cleaned.map { $0.dryRun || toTrash ? 0 : $0.freedBytes } ?? 0)
        if settings.warnWhenSpaceIsLow, result.volume.totalBytes > 0, free < settings.lowSpaceBytes {
            sentences.append("\(result.volume.name) has \(size(free)) free")
        }

        // What the checks flag in amber or red: new startup items, something Protection found.
        for section in [SectionID.startup, .protection] {
            guard let summary = result.summary(of: section), let flag = summary.attention,
                  flag.tone == .amber || flag.tone == .red, !flag.text.isEmpty
            else { continue }
            sentences.append("\(summary.title): \(flag.text)")
        }

        if let cleaned, !cleaned.dryRun {
            let failed = cleaned.outcomes.reduce(0) { $0 + $1.failures.count }
            if failed > 0 {
                sentences.append("\(ByteFormat.count(failed)) \(failed == 1 ? "thing" : "things") could not be removed")
            }
        }

        guard let title = sentences.first else { return nil }
        let rest = sentences.dropFirst().map { $0 + "." }.joined(separator: " ")
        return ScheduledNotice(title: title, body: rest.isEmpty ? "Open Sauber to see the details." : rest)
    }
}

/// What the last weekly scan found and did, with what the user was told. Kept until the next
/// weekly scan replaces it.
public struct ScheduledScanRecord: Sendable, Codable {
    public var result: ScanResult
    /// What was removed after the scan, when Settings asks for that.
    public var cleaned: CleanSummary?
    /// What the user was told.
    public var notice: ScheduledNotice?

    public init(result: ScanResult, cleaned: CleanSummary? = nil, notice: ScheduledNotice? = nil) {
        self.result = result
        self.cleaned = cleaned
        self.notice = notice
    }

    /// Where the record is kept.
    public static func file(_ context: AppContext) -> URL {
        context.paths.state.appendingPathComponent("scheduled-scan.json")
    }

    /// The last record, or nil if there is none or it cannot be read.
    public static func read(_ context: AppContext) -> ScheduledScanRecord? {
        guard !context.isDemo, let data = try? Data(contentsOf: file(context)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ScheduledScanRecord.self, from: data)
    }

    /// Saves the record over the one before. The demo saves nothing.
    public func write(_ context: AppContext) throws {
        guard !context.isDemo else { return }
        try FileManager.default.createDirectory(at: context.paths.state, withIntermediateDirectories: true)
        try Data(CLIText.json(self).utf8).write(to: Self.file(context), options: .atomic)
    }
}
