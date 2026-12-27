import Observation
import SauberCore
import SwiftUI

/// The state of the whole app: which section is showing, where the scan is, and the model
/// behind every section.
@Observable
public final class AppModel {
    /// Where the Overview is in its loop: scan, look, clean, done.
    public enum Phase: Sendable, Equatable { case ready, scanning, results, cleaning, done }

    /// What became of what the last clean removed.
    enum CleanFate: Sendable, Equatable {
        /// Deleted, and all of it can be made or downloaded again.
        case deleted
        /// Deleted, with rows among it that hold data. The user was asked first.
        case deletedWithData
        /// The user's own files are in the Trash; the rest was deleted.
        case ownFilesInTrash
        /// Settings sends caches and build folders to the Trash too.
        case allInTrash
    }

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
    /// When the last clean ended.
    public private(set) var lastClean: Date?
    /// The clean ended a moment ago, and its result has just come up.
    var hasJustCleaned: Bool { lastClean.map { Date().timeIntervalSince($0) < 2 } ?? false }
    private(set) var cleanFate: CleanFate = .deleted
    /// What of the last clean is in the Trash, so it still takes up space.
    private(set) var trashedBytes: Int64 = 0
    /// The weekly scan, when it ran after the app last looked at the disk itself.
    private(set) var scheduledScan: ScheduledScanRecord?
    /// Free space before the last clean, for "Free before → Free now".
    public private(set) var freeBeforeClean: Int64 = 0
    /// The first-run sheet that asks for Full Disk Access.
    public var showsOnboarding = false
    /// A link that came while the first-run sheet was up. It is followed when the sheet closes.
    @ObservationIgnored var heldLink: URL?
    /// Stop was chosen while the Overview's clean went through the sections.
    @ObservationIgnored private var stopsClean = false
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
    public let settingsActions: SettingsActions
    public let putBack: PutBackModel
    /// The agents that work with this app.
    @ObservationIgnored public private(set) lazy var agents = AgentService(app: self)
    /// Stays beside System Settings while Full Disk Access is turned on.
    @ObservationIgnored public private(set) lazy var accessGuide = AccessGuideController(app: self)

    private var scanTask: Task<Void, Never>?
    /// Brings the helper tool to this version at start-up.
    @ObservationIgnored private var helperCheck: Task<HelperRefresh.Outcome, Never>?
    @ObservationIgnored private var hasStarted = false
    /// What Developer had found when the last clean began, for "more in Developer".
    public private(set) var developerFoundBeforeClean: Int64 = 0
    private var lastScanSeconds: Double

    /// Reads the disk's three numbers.
    @ObservationIgnored private let diskReader: @Sendable () -> VolumeInfo
    /// Counts the readings that were asked for, so a slow one does not undo a newer one.
    @ObservationIgnored private var volumeReads = 0
    @ObservationIgnored private let notifier: AppNotifier
    /// How often the free space is read while something shows it or watches it.
    @ObservationIgnored private let watchInterval: Duration
    @ObservationIgnored private var volumeWatch: Task<Void, Never>?
    @ObservationIgnored private var changeWatch: Task<Void, Never>?
    /// The user has been told that space is low, and it has not recovered since.
    @ObservationIgnored private var hasWarnedOfLowSpace = false
    @ObservationIgnored private var isWarning = false
    /// The weekly scan that already made the app look for itself, by its date.
    @ObservationIgnored private var followedScan: Date?

    public convenience init(context: AppContext) {
        self.init(context: context, notifier: .standard(for: context))
    }

    /// With the parts that reach outside replaced, for tests.
    init(
        context: AppContext, notifier: AppNotifier, diskReader: (@Sendable () -> VolumeInfo)? = nil,
        watchInterval: Duration = .seconds(180)
    ) {
        let home = context.env.home.path, isDemo = context.isDemo
        // A new URL each time: a URL remembers what it was told about its volume.
        let startupDisk: @Sendable () -> VolumeInfo = {
            isDemo ? .demo : VolumeInfo.of(URL(fileURLWithPath: home))
        }
        let read = diskReader ?? startupDisk
        self.context = context
        self.notifier = notifier
        self.diskReader = read
        self.watchInterval = watchInterval
        self.settings = SettingsModel(store: context.settings)
        self.volume = read()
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
        self.settingsActions = SettingsActions(context: context, settings: settings)
        self.putBack = PutBackModel(context: context)
        self.lastScanSeconds = Self.lastScanFile(context).text.flatMap(Double.init) ?? 60
        self.hasWarnedOfLowSpace = Self.lowSpaceFile(context).written != nil
        settingsActions.settingsChanged = { [weak self] in self?.notificationsMayBeNeeded(from: $0, to: $1) }
        settingsActions.scopeChanged = { [weak self] in self?.developer.applyScope($0) }
        updates.settings = settings
        updates.isBusy = { [weak self] in self?.isBusy ?? false }
        updates.beforeReopen = { [weak self] in self?.noteWhereItWas() }
    }

    /// The sections in the order of the sidebar.
    public var sections: [any SectionModel] { SectionID.allCases.compactMap(model(for:)) }

    /// Which Sauber this is. See `Edition`.
    public var edition: Edition { context.env.edition }
    /// The sections this edition has. The App Store's has no Protection: nearly every check
    /// there asks a system tool, and it starts none.
    public var availableSections: [SectionID] {
        SectionID.allCases.filter { $0 != .protection || edition.has(.malwareScan) }
    }
    /// The sections in the sidebar. Most people have nothing of a developer's on their Mac,
    /// so Developer is there once a scan has found some, or while it is open.
    public var visibleSections: [SectionID] {
        availableSections.filter { $0 != .developer || showsDeveloper }
    }
    var showsDeveloper: Bool {
        developer.totals.foundBytes > 0 || developer.report?.rows.isEmpty == false || selection == .developer
    }

    /// What a section is called. In the App Store edition Maintenance has no tasks left, only
    /// the record of what Sauber removed, and is named after that.
    public func title(of section: SectionID) -> String {
        section == .maintenance && !edition.has(.maintenance) ? L("Activity") : section.title
    }
    /// The panes of Settings this edition has.
    public var visibleSettingsTabs: [SettingsTab] {
        SettingsTab.allCases.filter { tab in
            switch tab {
            case .updates: edition.has(.updater)
            case .agents: edition.has(.agents)
            default: true
            }
        }
    }

    /// Something is being scanned, removed or changed. An update waits for it, and closing
    /// the last window does not end the app. An update itself does not count: it would wait
    /// for itself.
    public var isBusy: Bool { busyWork != nil }

    /// What Sauber is busy with, as the Updates pane names it.
    public enum BusyWork: Sendable, Equatable { case scan, clean, other }

    public var busyWork: BusyWork? {
        if phase == .cleaning { return .clean }
        if isChanging, !protection.isDeepScanning { return .other }
        if phase == .scanning || protection.isDeepScanning || sections.contains(where: { $0.phase.isScanning }) { return .scan }
        return nil
    }

    /// Something is being removed or changed, by the Overview, in a section, in the popover
    /// or in Settings.
    private var isChanging: Bool {
        phase == .cleaning || sections.contains { $0.isWorking } || stats.isEmptyingTrash || access.helperIsBusy || putBack.isWorking
    }

    /// Whether the app may end when its last window closes. With the menu bar item there is
    /// a way back to it, so it stays. Without one it ends, unless it is in the middle of
    /// something or an update is on its way.
    public var endsWithLastWindow: Bool {
        !settings.value.showMenuBarItem && !isBusy && !updates.needsTheApp
    }

    // MARK: - Start-up and coming back

    /// What runs once when the app starts, whether or not a window is open.
    public func start() async {
        guard !context.isDemo, !hasStarted else { return }
        hasStarted = true
        // After an update the helper that is running is still the old one. That is put right
        // below, once, so the Maintenance screen need not look.
        maintenance.checksHelperVersion = false
        let was = ReopenState.take(context)
        // Set before anything can start a scan: a scan asks the helper too, and waits for this.
        let helperCheck = Task { [helper = context.helper] in await Self.renew(helper, afterUpdate: was != nil) }
        self.helperCheck = helperCheck
        beginFirstRun()
        // Before anything that may take its time: an agent may be what opened the app.
        agents.matchSettings()
        if let was { reopen(where: was) }
        noteScheduledScan()
        watchForChanges()
        watchVolume()
        await context.log.prune(olderThanDays: settings.value.logRetentionDays)
        let helper = await helperCheck.value
        if case .failed(let why) = helper { maintenance.noteHelperProblem(why) }
        if helper != .current {
            await access.refreshHelper()
            if maintenance.report != nil { await maintenance.refresh() }
        }
        if edition.has(.updater) { await updates.start(helper: helper) }
        if edition.has(.weeklyScan) { await matchSchedule() }
    }

    /// Puts the weekly scan's launch agent in line with the settings: missing, left over, or
    /// written by an earlier version that started another program.
    private func matchSchedule() async {
        guard context.settings.isTrustworthy else { return }
        let wanted = settings.value
        let schedule = MaintenanceScanner(context: context).schedule
        let matches = await Task.detached { wanted.weeklyScan ? schedule.isInstalled : !schedule.hasAgent }.value
        if !matches { await maintenance.applySchedule(settings.value) }
    }

    /// Registers the helper again if it is not from this version. Right after an update that
    /// goes for one that does not answer as well: what macOS has on file for it may be the
    /// app that was replaced.
    private static func renew(_ helper: any PrivilegedHelper, afterUpdate: Bool) async -> HelperRefresh.Outcome {
        let outcome = await HelperRefresh.refreshIfOutdated(helper)
        guard afterUpdate, outcome == .current, await helper.status() == .installed, await helper.version() == nil
        else { return outcome }
        do {
            try await helper.uninstall()
            try await helper.install()
            return .refreshed(from: "")
        } catch {
            return .failed("\(error)")
        }
    }

    /// The user came back to the app: from System Settings, from Finder, or by way of a
    /// notification.
    public func becameActive() {
        guard !context.isDemo else { return }
        access.refresh()
        refreshVolume()
        // macOS can say this while the app is still starting. Then start-up looks itself.
        if hasStarted { noteScheduledScan() }
    }

    /// Written down right before an update restarts the app.
    private func noteWhereItWas() {
        ReopenState(section: selection, hadScan: lastScan != nil || phase == .scanning).write(context)
    }

    /// The first launch after an update: back to the section that was open, and if there was
    /// a scan, a new one.
    private func reopen(where was: ReopenState) {
        if selection == .overview { selection = was.section }
        if was.hadScan, !showsOnboarding { startScan() }
    }

    /// Looks whether the weekly scan ran since the app last scanned. If so, its result is
    /// shown, and the first time the app scans for itself so that the details are there. A
    /// list the user already has in front of them is left alone.
    func noteScheduledScan() {
        guard let record = ScheduledScanRecord.read(context) else { return }
        // The file with the last scan's duration is written when a scan ends.
        let looked = lastScan ?? Self.lastScanFile(context).written ?? .distantPast
        guard record.result.date > looked else {
            scheduledScan = nil
            return
        }
        scheduledScan = record
        guard phase == .ready, !showsOnboarding, followedScan != record.result.date else { return }
        followedScan = record.result.date
        startScan()
    }

    /// Follows one of Sauber's own links, such as `sauber://systemJunk?kind=logs`. A link goes
    /// somewhere and never does anything.
    public func open(_ link: URL) {
        guard let route = AgentRoute(link), let screen = AgentScreen(name: route.screen) else { return }
        guard !showsOnboarding else {
            heldLink = link
            return
        }
        if case .section(let section) = screen, !availableSections.contains(section) { return }
        if case .settings(let tab) = screen, !visibleSettingsTabs.contains(tab) { return }
        try? route.go(in: self)
        if case .settings(let tab) = screen { openSettings(tab) }
        if let row = route.params["row"] {
            agents.window.main.board.bringIntoSight(row: row)
        } else if route.params["label"] != nil || route.params["bundle"] != nil {
            Task { await bringLinkedRowIntoSight(screen) }
        }
    }

    /// Scrolls to the job or the app a link named, once its list is there: a link to a list
    /// that was not read yet has it read first.
    private func bringLinkedRowIntoSight(_ screen: AgentScreen) async {
        guard case .section(let section) = screen, let model = model(for: section) else { return }
        let limit = ContinuousClock.now + .seconds(120)
        while model.phase != .ready, ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(200)) }
        guard selection == section else { return }
        let row: String? = switch section {
        case .startup: startup.selectedID
        case .applications: applications.tab == .leftovers ? applications.focusedLeftover : applications.focusedApp
        default: nil
        }
        // After the list has been drawn with the row in it.
        try? await Task.sleep(for: .milliseconds(150))
        if let row { agents.window.main.board.bringIntoSight(row: row) }
    }

    // MARK: - What the Overview shows

    /// The sections whose findings the Overview offers to clean, in the order they are cleaned.
    public var cleaningSections: [any CleaningSectionModel] { [developer, systemJunk, largeFiles] }
    /// Those the Overview lists: the largest first once there are sizes, and Developer only
    /// where something of it was found.
    var listedSections: [any CleaningSectionModel] {
        let listed: [any CleaningSectionModel] = [systemJunk, largeFiles] + (developer.totals.foundBytes > 0 ? [developer] : [])
        guard phase != .ready, phase != .scanning else { return listed }
        return listed.enumerated().sorted {
            ($0.element.totals.foundBytes, $1.offset) > ($1.element.totals.foundBytes, $0.offset)
        }.map(\.element)
    }
    /// What the scan that is running has found up to now.
    var foundSoFar: Int64 { context.isDemo ? Int64(Double(safeBytes) * demoScan.found) : safeBytes }
    /// The demo's scan, as far as it has come.
    var demoScan: DemoScan { DemoScan(progress: scanProgress) }
    /// How long the demo takes for a scan and a clean, as a share of what it usually takes.
    @ObservationIgnored var demoPace = 1.0
    /// The sections the Overview only reports on.
    public var checkedSections: [any SectionModel] { edition.has(.malwareScan) ? [applications, startup, protection] : [applications, startup] }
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
    ///
    /// These are figures for the startup disk, so a virtual machine on an external drive
    /// that the user ticked in Developer is not part of them.
    public var safeBytes: Int64 { cleaningSections.reduce(0) { $0 + startupSelectedBytes($1) } }
    private func startupSelectedBytes(_ model: any CleaningSectionModel) -> Int64 {
        max(model.selectedBytes - (model.section == .developer ? developer.selectedBytesOnOtherDisks : 0), 0)
    }
    public var selectedItems: Int { cleaningSections.reduce(0) { $0 + $1.selectedItems } }
    /// Worth a look: what was found and is not selected.
    public var reviewBytes: Int64 {
        cleaningSections.reduce(0) { $0 + max($1.totals.foundBytes - startupSelectedBytes($1), 0) }
    }
    public var keepBytes: Int64 { max(volume.usedBytes - safeBytes - reviewBytes, 0) }
    /// What will be free after a clean. What goes to the Trash does not count: it takes up
    /// its space until the Trash is emptied.
    public var freeAfterCleaning: Int64 { volume.freeBytes + max(safeBytes - bytesForTrash, 0) }

    /// How much of what is selected goes to the Trash.
    private var bytesForTrash: Int64 {
        let cachesToo = settings.value.cacheRemoval == .trash
        let parts = developer.report?.selectedParts(developer.selection) ?? []
        let junk = (systemJunk.report?.items ?? []).filter { $0.source == .files && systemJunk.isSelected($0) }
        return largeFiles.selectedBytes + (cachesToo ? junk.reduce(0) { $0 + $1.bytes } : 0)
            + parts.filter { $0.method == .trash || (cachesToo && !$0.method.isCommand) }.reduce(0) { $0 + $1.bytes }
    }

    /// Selected rows that hold data nothing can bring back. A clean leaves them out unless
    /// the user was asked about them by name.
    public var selectedRowsHoldingData: [DeveloperRow] { developer.selectedRowsHoldingData }

    /// A section that is being scanned or cleaned on its own screen right now. Its list is
    /// about to change, so the Overview does not clean from it.
    public var sectionAtWork: SectionID? {
        cleaningSections.first { $0.phase.isScanning || $0.isWorking }?.section
    }

    /// Whether the Clean buttons of the Overview and the menu bar may be pressed. While the
    /// Trash is being emptied nothing new is put in it.
    public var canClean: Bool {
        phase == .results && safeBytes > 0 && sectionAtWork == nil && !stats.isEmptyingTrash
    }

    /// Whether the Trash may be emptied. Not while something is being cleaned: that can move
    /// the user's own files there, and they would be deleted without having been asked about.
    public var canEmptyTrash: Bool {
        phase != .cleaning && !protection.isClearing
            // Protection also works through its deep scan, which only reads.
            && !sections.contains { $0.section != .protection && $0.isWorking }
    }

    public var units: ByteUnits { settings.value.units }

    /// The small figure beside a section in the sidebar. The sections write it in the units
    /// of the settings file, which cannot be observed, so the setting is read here too:
    /// whoever shows the figure is then drawn again when the units change.
    func sidebarBadge(for section: SectionID) -> String? {
        _ = units
        return model(for: section)?.sidebarBadge
    }

    /// What a section is looking at right now, for the line under the headline.
    public var currentActivity: String {
        if context.isDemo { return demoScan.activity }
        for m in scannedSections {
            if case .scanning(let what) = m.phase, !what.isEmpty { return what }
        }
        return ""
    }

    // MARK: - Scan

    public func startScan() {
        guard phase != .scanning, phase != .cleaning else { return }
        if context.isDemo {
            playDemoScan()
            return
        }
        phase = .scanning
        scanProgress = 0
        secondsLeft = Int(lastScanSeconds)
        cleanSummary = nil
        let models = scannedSections
        let estimate = max(lastScanSeconds, 5)
        let previous = scanTask

        scanTask = Task { [weak self] in
            // The sections of a scan that was stopped take a moment to end. Until they have,
            // they would not start another one.
            await previous?.value
            // At start-up the helper may be on its way out to make room for its new version.
            _ = await self?.helperCheck?.value
            guard !Task.isCancelled else { return }
            let started = Date()
            let ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled, let self, self.phase == .scanning else { return }
                    let elapsed = Date().timeIntervalSince(started)
                    let done = Double(models.filter { $0.phase == .ready }.count) / Double(max(models.count, 1))
                    self.scanProgress = min(max(done, min(elapsed / estimate, 0.95)), 0.99)
                    self.secondsLeft = max(Int((estimate - elapsed).rounded()), 1)
                }
            }
            await withTaskGroup(of: Void.self) { group in
                for m in models {
                    group.addTask { await Self.look(m) }
                }
            }
            ticker.cancel()
            guard let self, !Task.isCancelled else { return }
            let seconds = Date().timeIntervalSince(started)
            await self.readVolume()
            guard !Task.isCancelled else { return }
            self.lastScan = Date()
            self.scheduledScan = nil
            self.lastScanSeconds = seconds
            Self.lastScanFile(self.context).write("\((seconds * 10).rounded() / 10)")
            self.scanProgress = 1
            self.phase = .results
            await self.context.log.record(ActivityEntry(
                kind: .scan, title: L("Scan"),
                result: L("\(ByteFormat.string(self.safeBytes, units: self.units)) safe to clear"),
                bytes: self.safeBytes))
        }
    }

    /// Has one section look at the disk. A section that is already scanning on its own
    /// screen does not start again, so that scan is waited for and counts.
    static func look(_ m: any SectionModel) async {
        // These do not scan while they remove something. The others can.
        let waitsForWork = m is any CleaningSectionModel || m.section == .applications
        var joined = false
        while m.phase.isScanning || (waitsForWork && m.isWorking) {
            joined = m.phase.isScanning
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
        }
        if joined, m.phase == .ready { return }
        await m.scan()
    }

    public func stopScan() {
        // The task is kept: the next scan waits for it to end.
        scanTask?.cancel()
        if phase == .scanning { phase = lastScan == nil ? .ready : .results }
    }

    // MARK: - Clean

    /// Removes what is selected in the cleaning sections. Rows that hold data are left out
    /// and stay ticked, unless `includingData` says that the user was asked about them.
    /// Stops whatever clean is running, after the item in hand. What is removed stays
    /// removed; the rest stays where it is.
    public func stopCleaning() {
        stopsClean = true
        developer.stopCleaning()
        systemJunk.stopCleaning()
    }

    public func cleanSelected(includingData: Bool = false) async {
        guard canClean else { return }
        let data = selectedRowsHoldingData
        let dataBytes = data.reduce(0) { $0 + $1.bytes(developer.selection(of: $1)) }
        guard includingData || safeBytes > dataBytes else { return }
        developerFoundBeforeClean = developer.totals.foundBytes
        freeBeforeClean = volume.freeBytes
        if context.isDemo {
            await playDemoClean()
            return
        }
        phase = .cleaning
        let start = Date()
        var summary = CleanSummary()
        let ticks = includingData ? [:] : untick(data)
        let bound = trashBound()
        var work = cleaningSections.filter { $0.selectedBytes > 0 }
        if !includingData, !selectedRowsHoldingData.isEmpty {
            // They could not be left out, so nothing of that section is touched.
            work.removeAll { $0.section == .developer }
            summary.outcomes.append(CleanOutcome(
                id: "developer.data", section: .developer, title: SectionID.developer.title,
                skipped: L("rows that hold data are selected")))
        }
        stopsClean = false
        for (i, m) in work.enumerated() {
            // Stop was chosen: the sections that were not begun stay as they are.
            if stopsClean { break }
            cleanProgress = CleanProgress(done: i, total: work.count, title: m.section.title, freedBytes: summary.freedBytes)
            guard !m.phase.isScanning, !m.isWorking else {
                // Started on the section's own screen while the sections before it were cleaned.
                summary.outcomes.append(CleanOutcome(
                    id: "\(m.section.rawValue).busy", section: m.section, title: m.section.title,
                    skipped: L("it was being scanned or cleaned on its own screen")))
                continue
            }
            summary.merge(await m.cleanSelected(dryRun: false))
        }
        tickAgain(ticks)
        summary.seconds = Date().timeIntervalSince(start)
        cleanProgress = nil
        cleanSummary = summary
        let trashed = summary.outcomes.filter { $0.removedItems > 0 && bound($0) }
        trashedBytes = trashed.reduce(0) { $0 + $1.freedBytes }
        cleanFate = if !trashed.isEmpty {
            settings.value.cacheRemoval == .trash ? .allInTrash : .ownFilesInTrash
        } else {
            includingData && !data.isEmpty ? .deletedWithData : .deleted
        }
        await readVolume()
        lastClean = Date()
        phase = .done
    }

    /// Takes the ticks off some Developer rows and says what they were.
    private func untick(_ rows: [DeveloperRow]) -> [String: DeveloperSelection] {
        var was: [String: DeveloperSelection] = [:]
        for row in rows {
            was[row.id] = developer.selection(of: row)
            set(row, to: .nothing)
        }
        return was
    }

    private func tickAgain(_ ticks: [String: DeveloperSelection]) {
        for row in developer.report?.rows ?? [] {
            if let was = ticks[row.id] { set(row, to: was) }
        }
    }

    /// A row's checkbox goes round three states at most.
    private func set(_ row: DeveloperRow, to wanted: DeveloperSelection) {
        for _ in 0..<3 where developer.selection(of: row) != wanted { developer.toggle(row) }
    }

    /// Tells, for a clean that is about to start, which outcomes are moves to the Trash.
    private func trashBound() -> (CleanOutcome) -> Bool {
        let cachesToo = settings.value.cacheRemoval == .trash
        let parts = developer.report?.selectedParts(developer.selection) ?? []
        let own = Set(parts.filter { $0.method == .trash }.map(\.id))
        // A tool that cleans its own cache and the helper delete, whatever the setting says.
        let deleted = Set(parts.filter(\.method.isCommand).map(\.id))
            .union((systemJunk.report?.items ?? []).filter { $0.source != .files }.map(\.id))
        return { outcome in
            outcome.section == .largeFiles || own.contains(outcome.id) || (cachesToo && !deleted.contains(outcome.id))
        }
    }

    /// Leaves the "done" screen and looks at the disk again.
    public func finishClean() {
        guard phase == .done else { return }
        phase = .results
        startScan()
    }

    // MARK: - Free space

    /// Reads the disk's three numbers again and shows them when they arrive.
    public func refreshVolume() {
        Task { await readVolume() }
    }

    /// macOS can take a moment to work out what is free, so it is asked off the main actor.
    func readVolume() async {
        guard !context.isDemo else { return }
        volumeReads += 1
        let mine = volumeReads
        let read = diskReader
        let found = await Task.detached { read() }.value
        guard mine == volumeReads, found != volume else { return }
        volume = found
    }

    /// Reads the free space again whenever something has been removed, wherever that was:
    /// on a section's own screen, or the Trash in the popover.
    private func watchForChanges() {
        changeWatch = Task { [weak self] in
            await observing({ [weak self] in self?.isChanging ?? false }) { [weak self] changing in
                guard let self else { return false }
                if !changing { await self.readVolume() }
                return true
            }
        }
    }

    /// Keeps the free space up to date for the menu bar and for the warning, every few
    /// minutes for as long as the app runs.
    private func watchVolume() {
        let interval = watchInterval
        volumeWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                await self.lookAtFreeSpace()
            }
        }
    }

    /// One round of the watch. Reads nothing when nobody shows the figure or waits for it.
    func lookAtFreeSpace() async {
        let s = settings.value
        if !s.warnWhenSpaceIsLow { forgetLowSpaceWarning() }
        guard s.warnWhenSpaceIsLow || (s.showMenuBarItem && s.menuBarShowsFreeSpace) else { return }
        await readVolume()
        warnIfSpaceIsLow()
    }

    /// Posts one notice when the free space falls below the level in Settings, and none
    /// after that until the space has recovered. That takes a tenth more than the level, so
    /// a figure that hovers around it does not bring one notice after the other.
    @discardableResult
    func warnIfSpaceIsLow() -> Task<Void, Never>? {
        let s = settings.value, free = volume.freeBytes
        // A disk of size zero is one macOS would not say anything about.
        guard !context.isDemo, volume.totalBytes > 0 else { return nil }
        if free >= s.lowSpaceBytes + s.lowSpaceBytes / 10 { forgetLowSpaceWarning() }
        guard s.warnWhenSpaceIsLow, free < s.lowSpaceBytes, !hasWarnedOfLowSpace, !isWarning else { return nil }
        isWarning = true
        let notice = ScheduledNotice(
            title: L("\(volume.name) has \(size(free)) free"), body: L("Open Sauber to see what is safe to clear."))
        // The first notice may have to wait until the user has answered macOS's question.
        return Task {
            let posted = await notifier.post(notice)
            isWarning = false
            guard posted else { return }
            hasWarnedOfLowSpace = true
            Self.lowSpaceFile(context).write("warned")
        }
    }

    private func forgetLowSpaceWarning() {
        guard hasWarnedOfLowSpace else { return }
        hasWarnedOfLowSpace = false
        Self.lowSpaceFile(context).forget()
    }

    /// Call when settings changed: asks macOS for permission to post notifications when the
    /// weekly scan or the low-space warning was just switched on.
    func notificationsMayBeNeeded(from old: SauberSettings, to new: SauberSettings) {
        guard !context.isDemo,
              (new.weeklyScan && !old.weeklyScan) || (new.warnWhenSpaceIsLow && !old.warnWhenSpaceIsLow)
        else { return }
        let ask = notifier.ask
        Task { await ask() }
    }

    // MARK: - Demo

    /// Fills every section with the sample data and puts the Overview in
    /// the given phase.
    public func loadDemo(_ phase: Phase) {
        volume = .startup(context.env)
        scannedSections.forEach { $0.loadDemo() }
        duplicates.loadDemo()
        maintenance.loadDemo()
        diskMap.loadDemo()
        updates.loadDemo()
        stats.loadDemo()
        access.loadDemo()
        lastScan = Date().addingTimeInterval(-60)
        scheduledScan = nil
        cleanFate = .deleted
        trashedBytes = 0
        switch phase {
        case .ready:
            lastScan = nil
        case .scanning:
            showDemoScan(at: DemoScan.pictured.progress)
        case .results:
            break
        case .cleaning:
            showDemoCleaning()
        case .done:
            freeBeforeClean = volume.freeBytes
            developerFoundBeforeClean = developer.totals.foundBytes
            let dev = developer.selectedBytes, junk = systemJunk.selectedBytes
            cleanSummary = CleanSummary(
                freedBytes: dev + junk, removedItems: developer.selectedItems + systemJunk.selectedItems,
                outcomes: cleaningSections.filter { $0.selectedBytes > 0 }.map {
                    CleanOutcome(id: $0.section.rawValue, section: $0.section, title: $0.section.title,
                                 freedBytes: $0.selectedBytes, removedItems: $0.selectedItems, skipped: nil, failures: [])
                }, seconds: 38)
            volume.freeBytes += dev + junk
            systemJunk.cleanInDemo()
            lastClean = Date()
        }
        self.phase = phase
    }

    /// Puts the demo's scan at one moment.
    func showDemoScan(at progress: Double) {
        scanProgress = progress
        secondsLeft = demoScan.secondsLeft
    }

    /// Plays a scan of the sample disk, faster than a real one.
    private func playDemoScan() {
        phase = .scanning
        showDemoScan(at: 0)
        cleanSummary = nil
        scanTask = Task { [weak self, demoPace] in
            let frames = Int(DemoScan.playedIn * 30)
            for frame in 1...frames {
                try? await Task.sleep(for: .seconds(demoPace / 30))
                guard !Task.isCancelled, let self, self.phase == .scanning else { return }
                self.showDemoScan(at: Double(frame) / Double(frames))
            }
            self?.loadDemo(.results)
        }
    }

    /// Puts the demo's clean at one moment: 0 is its start. Later, as in a real clean, it names
    /// the row in hand and what is cleared so far.
    func showDemoCleaning(at progress: Double = 0) {
        let first = cleaningSections.first { $0.selectedBytes > 0 }?.section ?? .systemJunk
        let rows = systemJunk.selectedRows
        guard progress > 0, first == .systemJunk, !rows.isEmpty else {
            cleanProgress = CleanProgress(done: 0, total: 1, title: first.title, freedBytes: 0)
            return
        }
        let done = min(Int(progress * Double(rows.count)), rows.count - 1)
        cleanProgress = CleanProgress(done: done, total: rows.count, title: rows[done].title,
                                      freedBytes: Int64(Double(systemJunk.selectedBytes) * min(progress, 1)))
    }

    /// Plays a clean. Nothing is removed.
    private func playDemoClean() async {
        phase = .cleaning
        showDemoCleaning()
        try? await Task.sleep(for: .seconds(1.2 * demoPace))
        cleanProgress = nil
        loadDemo(.done)
    }

    // MARK: - Remembered between launches

    /// How long the last scan took. The file's own date says when it ended.
    static func lastScanFile(_ context: AppContext) -> StateFile { StateFile("last-scan-seconds", context) }

    /// There while the user has been told that space is low and it has not recovered.
    static func lowSpaceFile(_ context: AppContext) -> StateFile { StateFile("low-space-warned", context) }
}
