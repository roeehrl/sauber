import Foundation

/// Everything the user can set. Stored as one JSON file; a key that is missing from the file
/// takes its default, so old files keep working when settings are added.
public struct SauberSettings: Codable, Sendable, Equatable {
    public enum Appearance: String, Codable, Sendable, CaseIterable { case system, light, dark }
    public enum CacheRemoval: String, Codable, Sendable, CaseIterable { case delete, trash }
    public enum DeveloperScope: String, Codable, Sendable, CaseIterable { case staleOnly, everything }
    public enum AfterScheduledScan: String, Codable, Sendable, CaseIterable { case reportOnly, cleanSafe }
    public enum UpdateCheck: String, Codable, Sendable { case unanswered, on, off }
    /// How much of its work an agent shows in the window.
    public enum AgentShowing: String, Codable, Sendable, CaseIterable { case off, result, checkpoints, steps }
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

    // Agents
    /// Whether Sauber listens for agents at all. Off until the user asks for it: with the
    /// switch, or by connecting a client. An agent cannot change this.
    public var agentsEnabled = false
    public var agentShowing: AgentShowing = .checkpoints

    // Other apps
    /// The person closed the line that suggests LD Manager.
    public var hidesLDManagerHint = false

    public init() {}
}

/// Reads and writes the settings file. Safe to use from any thread.
public final class SettingsStore: @unchecked Sendable {
    private let file: URL?
    private let lock = NSLock()
    private var current: SauberSettings
    private var exclusionsAreLost: Bool
    /// The file holds something that could not be read. It is copied before it is replaced.
    private var keepsOldFile: Bool

    /// `file` nil keeps settings in memory only (tests, the demo).
    public init(file: URL?) {
        self.file = file
        let stored = Self.load(file)
        self.current = stored.settings
        self.exclusionsAreLost = stored.lostExclusions
        self.keepsOldFile = stored.isDamaged
    }

    public var value: SauberSettings {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// The settings file could not be read, or its exclusions could not, so Sauber does not
    /// know what the user wants left alone. Stays true, also after a restart, until the user
    /// changes the exclusions or says they are right with `confirmExclusions()`.
    public var lostExclusions: Bool {
        lock.lock()
        defer { lock.unlock() }
        return exclusionsAreLost
    }

    /// Whether Sauber may clean on the strength of these settings alone, with nobody
    /// watching. A scheduled clean must ask this first.
    public var isTrustworthy: Bool { !lostExclusions }

    /// Changes settings and saves them.
    public func update(_ change: (inout SauberSettings) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        let before = current.exclusions
        change(&current)
        if current.exclusions != before { exclusionsAreLost = false }
        save()
    }

    /// The user looked at the exclusions and they are right as they are now.
    public func confirmExclusions() {
        lock.lock()
        defer { lock.unlock() }
        guard exclusionsAreLost else { return }
        exclusionsAreLost = false
        save()
    }

    /// Call with the lock held.
    private func save() {
        guard let file else { return }
        if keepsOldFile {
            // Without a copy the old file stays: the new settings then last until Sauber quits.
            guard Self.setAside(file) else { return }
            keepsOldFile = false
        }
        Self.write(current, to: file, lostExclusions: exclusionsAreLost)
    }

    // MARK: - The file

    struct Stored {
        var settings = SauberSettings()
        var lostExclusions = false
        /// Part of the file, or all of it, could not be read and is worth keeping.
        var isDamaged = false
    }

    /// Written next to the settings while the exclusions are lost, so that saving another
    /// setting does not make the empty list look like the user's own.
    private static let lostKey = "exclusionsWereLost"

    /// Stored values laid over the defaults, so a missing key is never an error.
    static func read(_ file: URL?) -> SauberSettings { load(file).settings }

    static func load(_ file: URL?) -> Stored {
        guard let file else { return Stored() }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            // No file yet is the normal first start. Anything else is a file that is there
            // and cannot be read.
            return FSScan.exists(file) ? unreadable : Stored()
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return unreadable }

        var stored = Stored()
        stored.settings = settings(from: object)
        if let raw = object["exclusions"], !(raw is [String]) {
            // Whatever can still be read of the list is better than nothing.
            stored.settings.exclusions = (raw as? [Any])?.compactMap { $0 as? String } ?? []
            stored.lostExclusions = true
            stored.isDamaged = true
        }
        if object[lostKey] as? Bool == true { stored.lostExclusions = true }
        // Nothing may be cleaned unattended while it is not known what to leave alone.
        if stored.lostExclusions { stored.settings.afterScheduledScan = .reportOnly }
        return stored
    }

    private static var unreadable: Stored { Stored(lostExclusions: true, isDamaged: true) }

    /// Takes over each stored value on its own, so a bad one only resets that setting.
    private static func settings(from object: [String: Any]) -> SauberSettings {
        var settings = SauberSettings()
        guard let data = try? JSONEncoder().encode(settings),
              var values = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return settings }
        for (key, value) in object {
            guard let standard = values[key] else { continue }
            values[key] = value
            if let next = decode(values) {
                settings = next
            } else {
                values[key] = standard
            }
        }
        return settings
    }

    private static func decode(_ values: [String: Any]) -> SauberSettings? {
        guard let data = try? JSONSerialization.data(withJSONObject: values) else { return nil }
        return try? JSONDecoder().decode(SauberSettings.self, from: data)
    }

    /// Keeps the file as "settings.json.broken" beside it. A file kept earlier stays: the
    /// next one is "settings.json.broken-2". False when no copy could be made.
    private static func setAside(_ file: URL) -> Bool {
        guard FSScan.exists(file) else { return true }
        var copy = file.appendingPathExtension("broken")
        var number = 1
        while FSScan.exists(copy) {
            number += 1
            copy = file.appendingPathExtension("broken-\(number)")
        }
        if (try? FileManager.default.copyItem(at: file, to: copy)) != nil { return true }
        // A file that may not be read cannot be copied, but it can still be renamed.
        return (try? FileManager.default.moveItem(at: file, to: copy)) != nil
    }

    static func write(_ settings: SauberSettings, to file: URL?, lostExclusions: Bool = false) {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard var data = try? e.encode(settings) else { return }
        if lostExclusions, var values = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            values[lostKey] = true
            guard let marked = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
            else { return }
            data = marked
        }
        try? data.write(to: file, options: .atomic)
    }
}
