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
    /// The item an action is working on right now.
    public private(set) var busyID: String?
    public var isWorking: Bool { busyID != nil }
    /// The item the user asked to remove, until they confirm or cancel.
    public var pendingRemoval: StartupItem?
    /// System Settings was opened for the user to change something: look again when they
    /// come back.
    private var rescanWhenActive = false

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
        phase = .scanning("Startup items")
        let scanner = StartupScanner(context: context)
        let found = await scanner.scan { [weak self] text in
            Task { @MainActor in self?.scanning(text) }
        }
        // A scan that was stopped half way knows only half: keep what was there before.
        if !Task.isCancelled { report = found }
        phase = report == nil ? .idle : .ready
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
            notice = "\(current.name) was stopped and its file moved to the Trash."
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
            notice = "\(item.name) was stopped and its file moved to the Trash."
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
            notice = "\(item.displayPath) is no longer there. Scan again."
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
        guard rescanWhenActive, !context.isDemo, !phase.isScanning else { return }
        rescanWhenActive = false
        Task { await scan() }
    }

    public func clearNotice() {
        notice = nil
    }
}
