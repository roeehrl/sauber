import AppKit
import Observation
import SauberCore
import SwiftUI

/// The model behind Startup Items: the scan result, which row is selected, the search, and
/// the three things the user can do to an item: turn it off or on, reveal it, remove it.
@Observable
public final class StartupModel: SectionModel {
    public let section = SectionID.startup
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: StartupReport?

    /// The row the inspector explains. Nil picks the first new item, or the first row.
    public var selectedID: String?
    /// What is typed into the search field.
    public var query = ""
    /// Something the last action has to say. Shown in the footer in place of the usual note.
    public private(set) var notice: String?
    /// Counts up when the hint is closed, so the screen draws again: the settings store is
    /// not observed.
    private var hintChanges = 0
    /// The item an action is working on right now.
    public private(set) var busyID: String?
    public var isWorking: Bool { busyID != nil }
    /// The item the user asked to remove, until they confirm or cancel.
    public var pendingRemoval: StartupItem?
    /// System Settings was opened for the user to change something: look again when they
    /// come back.
    private var rescanWhenActive = false
    /// Where LD Manager is on this Mac, or nil. See `LDManager`.
    public private(set) var ldManager: URL?
    /// LD Manager is here, but in a version from before it could be sent to a job. It updates
    /// itself, so there is neither a button nor a suggestion until it has.
    public private(set) var ldManagerIsTooOld = false
    /// Looks for LD Manager. Tests put their own here.
    @ObservationIgnored var findLDManager: () -> (app: URL?, isTooOld: Bool) = { StartupModel.findLDManager() }
    /// Opens a link, in this app if one is named. Tests put their own here.
    @ObservationIgnored var openURL: (URL, URL?) -> Void = { link, app in
        guard let app else {
            NSWorkspace.shared.open(link)
            return
        }
        NSWorkspace.shared.open([link], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The LD Manager that opens `ldmanager://` links: asked of Launch Services, and taken
    /// only if it is LD Manager itself, so that another app that claims the links gets none.
    private static func findLDManager() -> (app: URL?, isTooOld: Bool) {
        let app = NSWorkspace.shared.urlsForApplications(toOpen: LDManager.probe)
            .first { Bundle(url: $0)?.bundleIdentifier == LDManager.bundleID }
        if let app { return (app, false) }
        return (nil, NSWorkspace.shared.urlForApplication(withBundleIdentifier: LDManager.bundleID) != nil)
    }
    /// A job a link asked for before the items were read.
    @ObservationIgnored private var wantedLabel: String?

    public init(context: AppContext) {
        self.context = context
    }

    // MARK: - What the Overview and the sidebar need

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? { attention?.text }
    /// The names of what was not there at the last scan, for the menu bar.
    public var newStartupItemNames: [String] { (report?.items ?? []).filter(\.isNew).map(\.name) }

    public func scan() async {
        phase = .scanning(L("Startup items"))
        let scanner = StartupScanner(context: context)
        let found = await scanner.scan { [weak self] text in
            Task { @MainActor in self?.scanning(text) }
        }
        // A scan that was stopped half way knows only half: keep what was there before.
        if !Task.isCancelled { report = found }
        phase = report == nil ? .idle : .ready
        lookForLDManager()
        if let label = wantedLabel, report != nil { show(label: label) }
    }

    private func scanning(_ what: String) {
        if phase.isScanning { phase = .scanning(what) }
    }

    public func loadDemo() {
        report = .demo()
        selectedID = nil
        query = ""
        notice = nil
        phase = .ready
    }

    // MARK: - What the screen shows

    public var loginItems: [StartupItem] { matching(report?.loginItems ?? []) }
    public var backgroundItems: [StartupItem] { matching(report?.backgroundItems ?? []) }
    public var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The item in the inspector: the one that was clicked while it is still listed,
    /// otherwise the first new item, otherwise the first row.
    public var selectedItem: StartupItem? {
        let visible = loginItems + backgroundItems
        return visible.first { $0.id == selectedID } ?? visible.first(where: \.isNew) ?? visible.first
    }

    private func matching(_ items: [StartupItem]) -> [StartupItem] {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return items }
        return items.filter { item in
            [item.name, item.vendor, item.label, item.kind.title, item.runs].contains {
                $0.range(of: words, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    public func select(_ item: StartupItem) {
        selectedID = item.id
    }

    // MARK: - Actions

    /// The switch in the "Allowed" column.
    public func setEnabled(_ item: StartupItem, _ on: Bool) async {
        guard busyID == nil else { return }
        selectedID = item.id
        if case .needsSystemSettings = await change(item.id, on) { openLoginItemsSettings() }
    }

    /// Turns an item on or off and says how it went. Nil when there was nothing to change or
    /// another item is being changed. Opens nothing.
    public func change(_ id: String, _ on: Bool) async -> StartupManager.Outcome? {
        guard busyID == nil, let current = report?.item(id), current.isOn != on else { return nil }
        notice = nil
        if context.isDemo {
            // Sample data: only the model changes.
            report?.setOn(id, on)
            return .changed(isOn: on, note: nil)
        }
        busyID = id
        let outcome = await StartupManager(context: context).setEnabled(current, on)
        busyID = nil
        apply(outcome, to: current)
        return outcome
    }

    /// The Remove button: asks first.
    public func askToRemove(_ item: StartupItem) {
        guard item.canRemove, busyID == nil else { return }
        pendingRemoval = item
    }

    /// Stops the launch agent and moves its file to the Trash. Where only the user can do it,
    /// System Settings opens, unless `opensSettings` is off.
    @discardableResult
    public func remove(_ item: StartupItem, opensSettings: Bool = true) async -> StartupManager.Outcome? {
        if pendingRemoval?.id == item.id { pendingRemoval = nil }
        guard busyID == nil, let current = report?.item(item.id), current.canRemove else { return nil }
        notice = nil
        if context.isDemo {
            report?.remove(item.id)
            notice = L("\(current.name) was stopped and its file moved to the Trash.")
            return .removed
        }
        busyID = item.id
        let outcome = await StartupManager(context: context).remove(current)
        busyID = nil
        if opensSettings, case .needsSystemSettings = outcome { openLoginItemsSettings() }
        apply(outcome, to: current)
        return outcome
    }

    private func apply(_ outcome: StartupManager.Outcome, to item: StartupItem) {
        switch outcome {
        case .changed(let isOn, let note):
            report?.setOn(item.id, isOn)
            notice = note
        case .removed:
            report?.remove(item.id)
            if selectedID == item.id { selectedID = nil }
            notice = L("\(item.name) was stopped and its file moved to the Trash.")
        case .needsSystemSettings(let what):
            notice = what
        case .refused(let why), .failed(let why):
            notice = why
        }
    }

    /// Shows the item's file in Finder.
    public func reveal(_ item: StartupItem) {
        guard !context.isDemo, let path = item.path else { return }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            notice = L("\(item.displayPath) is no longer there. Scan again.")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Opens System Settings at Login Items, where macOS lets the user change what Sauber
    /// may not.
    public func openLoginItemsSettings() {
        guard !context.isDemo, let url = URL(string: StartupManager.loginItemsSettings) else { return }
        rescanWhenActive = true
        NSWorkspace.shared.open(url)
    }

    /// Sauber came to the front again. If the user was sent to System Settings, what is
    /// listed may be out of date.
    public func appBecameActive() {
        lookForLDManager()
        guard rescanWhenActive, !context.isDemo, !phase.isScanning else { return }
        rescanWhenActive = false
        Task { await scan() }
    }

    public func clearNotice() {
        notice = nil
    }

    /// Whether this edition can turn items on and off and remove them. The App Store's
    /// cannot: that takes launchctl.
    public var canChange: Bool { context.env.edition.has(.startupControl) }

    // MARK: - LD Manager

    /// Whether the line that suggests LD Manager belongs under this item: it is a launchd
    /// job, LD Manager is not here, and the person has not closed the line.
    public func suggestsLDManager(for item: StartupItem) -> Bool {
        _ = hintChanges
        // The App Store does not want its apps to send people elsewhere for another one.
        return canChange && ldManager == nil && !ldManagerIsTooOld && LDManager.link(to: item) != nil && !context.settings.value.hidesLDManagerHint
    }

    /// Looks whether LD Manager is installed. Cheap: Launch Services knows.
    public func lookForLDManager() {
        let found: (app: URL?, isTooOld: Bool) = context.isDemo ? (nil, false) : findLDManager()
        if found.app != ldManager { ldManager = found.app }
        if found.isTooOld != ldManagerIsTooOld { ldManagerIsTooOld = found.isTooOld }
    }

    /// Shows the job in LD Manager, where it can be edited and where it says why it fails.
    public func openInLDManager(_ item: StartupItem) {
        guard !context.isDemo, let ldManager, let link = LDManager.link(to: item) else { return }
        openURL(link, ldManager)
    }

    /// Opens the page LD Manager is downloaded from.
    public func getLDManager() {
        guard !context.isDemo else { return }
        openURL(LDManager.downloadPage, nil)
    }

    public func hideLDManagerHint() {
        context.settings.update { $0.hidesLDManagerHint = true }
        hintChanges += 1
    }

    /// Selects the job with this launchd label, as a link from LD Manager asks. Before the
    /// first look the items are read first; that changes nothing.
    public func show(label: String) {
        guard let report else {
            wantedLabel = label
            if !phase.isScanning, !context.isDemo { Task { await scan() } }
            return
        }
        wantedLabel = nil
        query = ""
        if let item = report.items.first(where: { $0.label == label && $0.kind != .loginItem })
            ?? report.items.first(where: { $0.label == label }) {
            selectedID = item.id
            notice = nil
        } else {
            notice = L("Nothing with the label \(label) starts on its own here.")
        }
    }
}
