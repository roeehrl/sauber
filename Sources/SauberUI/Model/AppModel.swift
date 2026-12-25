import Observation
import SauberCore
import SwiftUI

/// The state of the whole app: which section is showing, where the scan is, and the model
/// behind every section.
@Observable
public final class AppModel {
    /// Where the Overview is in its loop: scan, look, clean, done.
    public enum Phase: Sendable, Equatable { case ready, scanning, results, cleaning, done }

    public let context: AppContext
    public let settings: SettingsModel

    public var selection: SectionID = .overview
    public private(set) var phase: Phase = .ready
    public private(set) var volume: VolumeInfo
    public private(set) var lastScan: Date?
    /// 0 to 1 while a scan runs.
    public private(set) var scanProgress: Double = 0
    public private(set) var secondsLeft: Int?
    public private(set) var cleanProgress: CleanProgress?
    public private(set) var cleanSummary: CleanSummary?
    /// Free space before the last clean, for "Free before → Free now".
    public private(set) var freeBeforeClean: Int64 = 0
    /// The first-run sheet that asks for Full Disk Access.
    public var showsOnboarding = false
    /// Opens the Settings window on a tab. The app sets this at start-up.
    public var openSettings: (SettingsTab) -> Void = { _ in }
    public var settingsTab: SettingsTab = .general

    public let systemJunk: SystemJunkModel
    public let developer: DeveloperModel
    public let largeFiles: LargeFilesModel
    public let duplicates: DuplicatesModel
    public let applications: ApplicationsModel
    public let startup: StartupModel
    public let maintenance: MaintenanceModel
    public let diskMap: DiskMapModel
    public let protection: ProtectionModel
    public let updates: UpdateModel
    public let stats: StatsModel
    public let access: AccessModel

    private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    /// What Developer had found when the last clean began, for "more in Developer".
    public private(set) var developerFoundBeforeClean: Int64 = 0
    private var scanStarted: Date?
    private var lastScanSeconds: Double

    public init(context: AppContext) {
        self.context = context
        self.settings = SettingsModel(store: context.settings)
        self.volume = VolumeInfo.startup(context.env)
        self.systemJunk = SystemJunkModel(context: context)
        self.developer = DeveloperModel(context: context)
        self.largeFiles = LargeFilesModel(context: context)
        self.duplicates = DuplicatesModel(context: context)
        self.applications = ApplicationsModel(context: context)
        self.startup = StartupModel(context: context)
        self.maintenance = MaintenanceModel(context: context)
        self.diskMap = DiskMapModel(context: context)
        self.protection = ProtectionModel(context: context)
        self.updates = UpdateModel(context: context)
        self.stats = StatsModel(context: context)
        self.access = AccessModel(context: context)
        self.lastScanSeconds = Self.readLastScanSeconds(context) ?? 60
        updates.settings = settings
        updates.isBusy = { [weak self] in self?.isBusy ?? false }
    }

    /// The sections in the order of the sidebar.
    public var sections: [any SectionModel] { SectionID.allCases.compactMap(model(for:)) }

    /// Something is being scanned, removed or changed. An update waits for it, and closing
    /// the last window does not end the app.
    public var isBusy: Bool {
        phase == .scanning || phase == .cleaning || sections.contains { $0.isWorking }
    }

    /// What runs once when the app starts, whether or not a window is open.
    public func start() async {
        guard !context.isDemo, !hasStarted else { return }
        hasStarted = true
        beginFirstRun()
        await context.log.prune(olderThanDays: settings.value.logRetentionDays)
        // After an update the helper that is running is still the old one.
        _ = await HelperRefresh.refreshIfOutdated(context.helper)
        await updates.start()
    }

    // MARK: - What the Overview shows

    /// The sections whose findings the Overview offers to clean, in the order it lists them.
    public var cleaningSections: [any CleaningSectionModel] { [developer, systemJunk, largeFiles] }
    /// The sections the Overview only reports on.
    public var checkedSections: [any SectionModel] { [applications, startup, protection] }
    /// Everything one scan looks at.
    public var scannedSections: [any SectionModel] { cleaningSections + checkedSections }

    public func model(for section: SectionID) -> (any SectionModel)? {
        switch section {
        case .overview: nil
        case .systemJunk: systemJunk
        case .developer: developer
        case .largeFiles: largeFiles
        case .duplicates: duplicates
        case .applications: applications
        case .startup: startup
        case .maintenance: maintenance
        case .diskMap: diskMap
        case .protection: protection
        }
    }

    /// Safe to clear: what is selected across the cleaning sections.
    public var safeBytes: Int64 { cleaningSections.reduce(0) { $0 + $1.selectedBytes } }
    public var selectedItems: Int { cleaningSections.reduce(0) { $0 + $1.selectedItems } }
    /// Worth a look: what was found and is not selected.
    public var reviewBytes: Int64 {
        cleaningSections.reduce(0) { $0 + max($1.totals.foundBytes - $1.selectedBytes, 0) }
    }
    public var keepBytes: Int64 { max(volume.usedBytes - safeBytes - reviewBytes, 0) }
    public var freeAfterCleaning: Int64 { volume.freeBytes + safeBytes }
    public var units: ByteUnits { settings.value.units }

    /// What a section is looking at right now, for the line under the headline.
    public var currentActivity: String {
        for m in scannedSections {
            if case .scanning(let what) = m.phase, !what.isEmpty { return what }
        }
        return ""
    }

    // MARK: - Scan

    public func startScan() {
        guard phase != .scanning, phase != .cleaning else { return }
        if context.isDemo {
            loadDemo(.results)
            return
        }
        phase = .scanning
        scanProgress = 0
        secondsLeft = Int(lastScanSeconds)
        cleanSummary = nil
        let started = Date()
        scanStarted = started
        let models = scannedSections
        let estimate = max(lastScanSeconds, 5)

        scanTask = Task { [weak self] in
            let ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard let self, self.phase == .scanning else { return }
                    let elapsed = Date().timeIntervalSince(started)
                    let done = Double(models.filter { $0.phase == .ready }.count) / Double(max(models.count, 1))
                    self.scanProgress = min(max(done, min(elapsed / estimate, 0.95)), 0.99)
                    self.secondsLeft = max(Int((estimate - elapsed).rounded()), 1)
                }
            }
            await withTaskGroup(of: Void.self) { group in
                for m in models {
                    group.addTask { await m.scan() }
                }
            }
            ticker.cancel()
            guard let self, !Task.isCancelled else { return }
            let seconds = Date().timeIntervalSince(started)
            self.volume = VolumeInfo.startup(self.context.env)
            self.lastScan = Date()
            self.lastScanSeconds = seconds
            Self.writeLastScanSeconds(seconds, self.context)
            self.scanProgress = 1
            self.phase = .results
            await self.context.log.record(ActivityEntry(
                kind: .scan, title: "Scan",
                result: "\(ByteFormat.string(self.safeBytes, units: self.units)) safe to clear",
                bytes: self.safeBytes))
        }
    }

    public func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        if phase == .scanning { phase = lastScan == nil ? .ready : .results }
    }

    // MARK: - Clean

    /// Removes what is selected in the cleaning sections.
    public func cleanSelected() async {
        guard phase == .results, safeBytes > 0 else { return }
        developerFoundBeforeClean = developer.totals.foundBytes
        freeBeforeClean = volume.freeBytes
        if context.isDemo {
            loadDemo(.done)
            return
        }
        phase = .cleaning
        let start = Date()
        var summary = CleanSummary()
        let work = cleaningSections.filter { $0.selectedBytes > 0 }
        for (i, m) in work.enumerated() {
            cleanProgress = CleanProgress(done: i, total: work.count, title: m.section.title, freedBytes: summary.freedBytes)
            summary.merge(await m.cleanSelected(dryRun: false))
        }
        summary.seconds = Date().timeIntervalSince(start)
        cleanProgress = nil
        cleanSummary = summary
        volume = VolumeInfo.startup(context.env)
        phase = .done
    }

    /// Leaves the "done" screen and looks at the disk again.
    public func finishClean() {
        guard phase == .done else { return }
        phase = .results
        startScan()
    }

    public func refreshVolume() {
        volume = VolumeInfo.startup(context.env)
    }

    // MARK: - Demo

    /// Fills every section with the sample data from the mockups and puts the Overview in
    /// the given phase.
    public func loadDemo(_ phase: Phase) {
        volume = .demo
        scannedSections.forEach { $0.loadDemo() }
        duplicates.loadDemo()
        maintenance.loadDemo()
        diskMap.loadDemo()
        updates.loadDemo()
        stats.loadDemo()
        access.loadDemo()
        lastScan = Date().addingTimeInterval(-60)
        switch phase {
        case .ready:
            lastScan = nil
        case .scanning:
            scanProgress = 0.62
            secondsLeft = 25
        case .results, .cleaning:
            break
        case .done:
            freeBeforeClean = volume.freeBytes
            developerFoundBeforeClean = developer.totals.foundBytes
            let dev = developer.selectedBytes, junk = systemJunk.selectedBytes
            cleanSummary = CleanSummary(
                freedBytes: dev + junk, removedItems: developer.selectedItems + systemJunk.selectedItems,
                outcomes: [
                    CleanOutcome(id: "dev", section: .developer, title: "Developer", freedBytes: dev,
                                 removedItems: developer.selectedItems, skipped: nil, failures: []),
                    CleanOutcome(id: "junk", section: .systemJunk, title: "System Junk", freedBytes: junk,
                                 removedItems: systemJunk.selectedItems, skipped: nil, failures: []),
                ], seconds: 38)
            volume.freeBytes += dev + junk
        }
        self.phase = phase
    }

    // MARK: - Remembering how long a scan takes

    private static func stateFile(_ context: AppContext) -> URL {
        context.paths.state.appendingPathComponent("last-scan-seconds")
    }

    private static func readLastScanSeconds(_ context: AppContext) -> Double? {
        guard !context.isDemo, let s = try? String(contentsOf: stateFile(context), encoding: .utf8) else { return nil }
        return Double(s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func writeLastScanSeconds(_ seconds: Double, _ context: AppContext) {
        guard !context.isDemo else { return }
        try? FileManager.default.createDirectory(at: context.paths.state, withIntermediateDirectories: true)
        try? String(format: "%.1f", seconds).write(to: stateFile(context), atomically: true, encoding: .utf8)
    }
}
