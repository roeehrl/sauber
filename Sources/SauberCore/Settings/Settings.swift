import Foundation

/// Everything the user can set. Stored as one JSON file; a key that is missing from the file
/// takes its default, so old files keep working when settings are added.
public struct SauberSettings: Codable, Sendable, Equatable {
    public enum Appearance: String, Codable, Sendable, CaseIterable { case system, light, dark }
    public enum CacheRemoval: String, Codable, Sendable, CaseIterable { case delete, trash }
    public enum DeveloperScope: String, Codable, Sendable, CaseIterable { case staleOnly, everything }
    public enum AfterScheduledScan: String, Codable, Sendable, CaseIterable { case reportOnly, cleanSafe }
    public enum UpdateCheck: String, Codable, Sendable { case unanswered, on, off }
    public enum KeepDuplicate: String, Codable, Sendable, CaseIterable { case oldest, newest }

    // General
    public var appearance: Appearance = .system
    public var units: ByteUnits = .decimal
    public var openAtLogin = false
    /// What happens to caches and build folders. The user's own files always go to the Trash.
    public var cacheRemoval: CacheRemoval = .delete
    public var logRetentionDays = 30
    public var hasFinishedFirstRun = false

    // Scanning
    public var largeFileMinimumBytes: Int64 = 1_000_000_000
    public var oldFileMinimumDays = 365
    public var keepDuplicate: KeepDuplicate = .oldest
    public var duplicateMinimumBytes: Int64 = 1_000_000

    // Developer
    public var developerScope: DeveloperScope = .staleOnly
    public var staleBuildFolderDays = 30
    public var staleSimulatorDays = 60
    /// Folders searched for projects. Empty means the whole home folder.
    public var projectFolders: [String] = []

    // Schedule
    public var weeklyScan = false
    /// 1 is Sunday.
    public var scheduleWeekday = 1
    public var scheduleHour = 10
    public var afterScheduledScan: AfterScheduledScan = .reportOnly
    public var warnWhenSpaceIsLow = true
    public var lowSpaceBytes: Int64 = 20_000_000_000

    // Menu bar
    public var showMenuBarItem = true
    public var menuBarShowsFreeSpace = false
    public var menuBarLiveFigures = true

    // Exclusions: paths a scan skips.
    public var exclusions: [String] = []

    // Updates
    public var updateCheck: UpdateCheck = .unanswered

    // Protection
    public var deepScanFolders: [String] = ["~/Downloads", "~/Desktop", "~/Documents", "/Applications"]
    public var virusTotalLookups = false

    public init() {}
}

/// Reads and writes the settings file. Safe to use from any thread.
public final class SettingsStore: @unchecked Sendable {
    private let file: URL?
    private let lock = NSLock()
    private var current: SauberSettings

    /// `file` nil keeps settings in memory only (tests, the demo).
    public init(file: URL?) {
        self.file = file
        self.current = Self.read(file)
    }

    public var value: SauberSettings {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// Changes settings and saves them.
    public func update(_ change: (inout SauberSettings) -> Void) {
        lock.lock()
        change(&current)
        let snapshot = current
        lock.unlock()
        Self.write(snapshot, to: file)
    }

    /// Stored values laid over the defaults, so a missing key is never an error.
    static func read(_ file: URL?) -> SauberSettings {
        let defaults = SauberSettings()
        guard let file, let stored = try? Data(contentsOf: file),
              let storedObject = try? JSONSerialization.jsonObject(with: stored) as? [String: Any],
              let defaultData = try? JSONEncoder().encode(defaults),
              var merged = try? JSONSerialization.jsonObject(with: defaultData) as? [String: Any]
        else { return defaults }
        for (k, v) in storedObject where merged[k] != nil { merged[k] = v }
        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              let settings = try? JSONDecoder().decode(SauberSettings.self, from: data)
        else { return defaults }
        return settings
    }

    static func write(_ settings: SauberSettings, to file: URL?) {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? e.encode(settings) { try? data.write(to: file, options: .atomic) }
    }
}
