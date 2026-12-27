import AppKit
import Observation
import SauberCore
import SwiftUI

/// The model behind the Applications screen: the scan's report, which list is showing,
/// what is ticked, and the actions (uninstall, reset, remove leftovers, open an updater).
@Observable
public final class ApplicationsModel: SectionModel {
    /// The four lists of the screen.
    public enum Tab: String, Sendable, CaseIterable, Identifiable {
        case all, unused, leftovers, updates

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .all: L("All")
            case .unused: L("Unused")
            case .leftovers: L("Leftovers")
            case .updates: L("Updates")
            }
        }
    }

    /// An action that waits for the user's yes.
    public enum Pending: Identifiable, Equatable {
        case uninstall([String])
        case reset(String)
        case leftovers([String])

        public var id: String {
            switch self {
            case .uninstall(let ids): "uninstall:" + ids.joined(separator: "|")
            case .reset(let id): "reset:" + id
            case .leftovers(let ids): "leftovers:" + ids.joined(separator: "|")
            }
        }
    }

    public let section = SectionID.applications
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: ApplicationsReport?

    public var tab: Tab = .all
    public var search = ""
    /// The apps ticked for uninstalling, by ID.
    public private(set) var selectedApps: Set<String> = []
    public private(set) var selectedLeftovers: Set<String> = []
    /// The row the inspector explains, per list.
    public var focusedApp: String?
    public var focusedLeftover: String?
    public var focusedUpdate: String?
    /// True while something is being moved to the Trash.
    public private(set) var isWorking = false
    /// Nothing may be ticked or removed: something is being moved, or a new scan is reading
    /// the disk and its report is about to replace this one.
    public var isBusy: Bool { isWorking || phase.isScanning }
    /// What the last action did, shown in the footer until the selection changes.
    public private(set) var lastResult: String?
    public var pending: Pending?

    /// Which parts are ticked for an app, where the user changed them. Apps not in here
    /// have the parts Sauber ticks for them.
    private var partChoices: [String: Set<String>] = [:]
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    @ObservationIgnored private var missingIcons: Set<String> = []
    /// An app a link asked for before the apps were read.
    @ObservationIgnored private var wantedBundle: String?

    public init(context: AppContext) {
        self.context = context
    }

    // MARK: - What the Overview and the sidebar ask

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? { attention?.text }

    public func scan() async {
        // A scan during a removal would list what is on its way to the Trash.
        guard !phase.isScanning, !isWorking else { return }
        if context.isDemo {
            loadDemo()
            return
        }
        phase = .scanning(L("Reading the Applications folders"))
        let scanner = ApplicationsScanner(context: context)
        let found = await scanner.scan { [weak self] text in
            Task { @MainActor in self?.noteProgress(text) }
        }
        // A scan that was stopped has measured only some apps. Keep what was there before.
        if Task.isCancelled {
            phase = report == nil ? .idle : .ready
            return
        }
        adopt(found)
        phase = .ready
        if let bundle = wantedBundle { show(bundle: bundle) }
    }

    /// Shows the app with this bundle ID, or what a removed one left behind, as a link from
    /// LD Manager asks. Before the first look the apps are read first; that changes nothing.
    public func show(bundle: String) {
        guard let report else {
            wantedBundle = bundle
            if !phase.isScanning { Task { await scan() } }
            return
        }
        wantedBundle = nil
        search = ""
        if let app = report.apps.first(where: { $0.bundleID.caseInsensitiveCompare(bundle) == .orderedSame }) {
            tab = .all
            focusedApp = app.id
            lastResult = nil
        } else if let left = report.leftovers.first(where: { $0.id.caseInsensitiveCompare(bundle) == .orderedSame }) {
            tab = .leftovers
            focusedLeftover = left.id
            lastResult = nil
        } else {
            lastResult = L("No app with the ID \(bundle) is installed, and none left anything behind.")
        }
    }

    public func loadDemo() {
        let demo = ApplicationsReport.demo()
        report = demo
        partChoices = [:]
        // The picture shows the unused apps ticked and iMovie in the inspector.
        selectedApps = Set(demo.unusedApps.map(\.id))
        selectedLeftovers = []
        focusedApp = demo.unusedApps.first?.id ?? demo.apps.first?.id
        focusedLeftover = demo.leftovers.first?.id
        focusedUpdate = demo.updates.first?.id
        lastResult = nil
        phase = .ready
    }

    private func noteProgress(_ text: String) {
        if phase.isScanning { phase = .scanning(text) }
    }

    /// Takes a new report. Nothing is ticked for the user: apps hold data.
    private func adopt(_ new: ApplicationsReport) {
        report = new
        let appIDs = Set(new.apps.filter(\.isRemovable).map(\.id))
        selectedApps.formIntersection(appIDs)
        selectedLeftovers.formIntersection(Set(new.leftovers.map(\.id)))
        partChoices = partChoices.filter { appIDs.contains($0.key) }
        if focusedApp.flatMap(new.app) == nil { focusedApp = (new.unusedApps.first ?? new.apps.first)?.id }
        if !new.leftovers.contains(where: { $0.id == focusedLeftover }) { focusedLeftover = new.leftovers.first?.id }
        if !updateRows.contains(where: { $0.id == focusedUpdate }) { focusedUpdate = updateRows.first?.id }
        lastResult = nil
    }

    // MARK: - The lists

    public var apps: [InstalledApp] { report?.apps ?? [] }
    public var leftovers: [Leftover] { report?.leftovers ?? [] }
    /// When the report was made: "3 weeks ago" is counted from here.
    public var scanned: Date { report?.scanned ?? Date() }

    public func count(_ tab: Tab) -> Int {
        switch tab {
        case .all: apps.count
        case .unused: report?.unusedApps.count ?? 0
        case .leftovers: leftovers.count
        case .updates: report?.updates.count ?? 0
        }
    }

    private func matches(_ app: InstalledApp) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        return [app.name, app.vendor, app.bundleID].contains { $0.localizedCaseInsensitiveContains(q) }
    }

    /// The rows of the All and Unused lists.
    public var visibleApps: [InstalledApp] {
        apps.filter { (tab != .unused || $0.isUnused) && matches($0) }
    }

    public var visibleLeftovers: [Leftover] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return leftovers }
        return leftovers.filter { $0.id.localizedCaseInsensitiveContains(q) || $0.name.localizedCaseInsensitiveContains(q) }
    }

    /// Apps with a newer version, then apps whose check failed. A failed check is listed,
    /// because it is not the same as "up to date".
    private var updateRows: [InstalledApp] {
        apps.filter { $0.update.update != nil } + apps.filter(\.update.isUnknown)
    }

    public var visibleUpdates: [InstalledApp] { updateRows.filter(matches) }

    /// The app, leftover or update the inspector shows for the current list.
    public var inspectedApp: InstalledApp? {
        switch tab {
        case .all, .unused:
            let rows = visibleApps
            return rows.first { $0.id == focusedApp } ?? rows.first
        case .updates:
            let rows = visibleUpdates
            return rows.first { $0.id == focusedUpdate } ?? rows.first
        case .leftovers:
            return nil
        }
    }

    public var inspectedLeftover: Leftover? {
        let rows = visibleLeftovers
        return rows.first { $0.id == focusedLeftover } ?? rows.first
    }

    // MARK: - The words at the top and the bottom

    public var summaryFigure: String {
        L("\(apps.count) apps")
    }

    public func summaryText(_ units: ByteUnits) -> String {
        guard let report else { return "" }
        let unused = report.unusedApps.count, updates = report.updates.count
        let text = L("using \(ByteFormat.string(report.totals.foundBytes, units: units)) with their data.")
        // Each case is a whole sentence, so that a language can order and inflect it as it needs.
        let more = switch (unused > 0, updates > 0) {
        case (true, true): L("\(unused) have not been opened in 6 months; \(L("\(updates) have updates")).")
        case (true, false): L("\(unused) have not been opened in 6 months.")
        case (false, true): L("\(updates) have updates.")
        case (false, false): L("All of them were opened in the last 6 months.")
        }
        return text + Localization.gap + more
    }

    public func panelTitle() -> String {
        switch tab {
        case .all: L("All apps")
        case .unused: L("Unused apps")
        case .leftovers: L("Leftovers")
        case .updates: L("Updates")
        }
    }

    public func panelNote(_ units: ByteUnits) -> String {
        switch tab {
        case .all: return "\(L("\(visibleApps.count) apps")) · \(L("largest first"))"
        case .unused: return "\(L("\(visibleApps.count) apps")) · \(L("not opened in 6 months"))"
        case .leftovers:
            let rows = visibleLeftovers
            return "\(L("\(rows.count) leftovers")) · \(ByteFormat.string(rows.reduce(0) { $0 + $1.bytes }, units: units))"
        case .updates:
            let failed = visibleUpdates.filter(\.update.isUnknown).count
            let found = L("\(visibleUpdates.count - failed) updates")
            return failed > 0 ? "\(found) · \(L("\(failed) could not be checked"))" : found
        }
    }

    public func footerNote(_ units: ByteUnits) -> String {
        if isWorking { return L("Moving to the Trash…") }
        if case .scanning(let what) = phase { return what.isEmpty ? L("Scanning again…") : L("Scanning again. \(what)") }
        if let lastResult { return lastResult }
        switch tab {
        case .all, .unused:
            let chosen = selectedRemovableApps
            guard !chosen.isEmpty else {
                return L("Tick the apps to uninstall. Apps and their data go to the Trash; your own files stay.")
            }
            let size = ByteFormat.string(chosen.reduce(0) { $0 + selectedBytes($1) }, units: units)
            let what = takes(chosen) { $0.isYourFiles }
                ? L("Apps, their data and the files of yours that you ticked go to the Trash.")
                : takes(chosen) { $0.needsHelper }
                    ? L("Apps and their data go to the Trash; system files are deleted.")
                    : L("Apps and their data go to the Trash; your own files stay.")
            return L("\(chosen.count) apps selected · \(size).") + Localization.gap + what
        case .leftovers:
            let chosen = leftovers.filter { selectedLeftovers.contains($0.id) }
            guard !chosen.isEmpty else {
                return L("Files of apps that are no longer installed. None is ticked for you; what you tick goes to the Trash.")
            }
            let size = ByteFormat.string(chosen.reduce(0) { $0 + $1.bytes }, units: units)
            return L("\(chosen.count) leftovers selected · \(size). They go to the Trash, where you can put them back.")
        case .updates:
            return L("Sauber does not install other apps' updates. Each app updates itself, through the App Store or through Homebrew.")
        }
    }

    // MARK: - Ticking

    public func isSelected(_ app: InstalledApp) -> Bool { selectedApps.contains(app.id) }

    public func toggle(_ app: InstalledApp) {
        guard app.isRemovable, !isBusy else { return }
        if !selectedApps.insert(app.id).inserted { selectedApps.remove(app.id) }
        lastResult = nil
    }

    /// The parts of an app that are ticked. The app itself always is.
    public func selectedParts(_ app: InstalledApp) -> Set<String> {
        partChoices[app.id] ?? Set(app.parts.filter { $0.selected && $0.blocked == nil }.map(\.id))
    }

    public func isSelected(_ part: AppPart, of app: InstalledApp) -> Bool {
        selectedParts(app).contains(part.id)
    }

    /// Whether a part's tick can be changed: not the app itself, which an uninstall always
    /// takes, and not a part Sauber keeps.
    public func canToggle(_ part: AppPart, of app: InstalledApp) -> Bool {
        part.kind != .bundle && part.blocked == nil && app.protection == nil
    }

    public func toggle(_ part: AppPart, of app: InstalledApp) {
        guard canToggle(part, of: app), !isBusy else { return }
        var chosen = selectedParts(app)
        if !chosen.insert(part.id).inserted { chosen.remove(part.id) }
        partChoices[app.id] = chosen
        lastResult = nil
    }

    /// The size of what an uninstall of this app would move, as ticked.
    public func selectedBytes(_ app: InstalledApp) -> Int64 {
        let chosen = selectedParts(app)
        return app.parts.filter { chosen.contains($0.id) }.reduce(0) { $0 + $1.bytes }
    }

    /// The ticked apps that may still be removed, in list order.
    public var selectedRemovableApps: [InstalledApp] {
        apps.filter { selectedApps.contains($0.id) && $0.isRemovable }
    }

    public func isSelected(_ leftover: Leftover) -> Bool { selectedLeftovers.contains(leftover.id) }

    public func toggle(_ leftover: Leftover) {
        guard !isBusy else { return }
        if !selectedLeftovers.insert(leftover.id).inserted { selectedLeftovers.remove(leftover.id) }
        lastResult = nil
    }

    /// Whether Reset has anything to do for this app.
    public func canReset(_ app: InstalledApp) -> Bool {
        let chosen = selectedParts(app)
        return app.isRemovable && app.parts.contains { $0.isAppData && $0.blocked == nil && chosen.contains($0.id) }
    }

    /// Whether an uninstall of these apps, as ticked, takes a part of this kind.
    private func takes(_ apps: [InstalledApp], _ isKind: (AppPart) -> Bool) -> Bool {
        apps.contains { app in app.parts.contains { isKind($0) && isSelected($0, of: app) } }
    }

    // MARK: - Asking first

    public func askToUninstallSelected() {
        let ids = selectedRemovableApps.map(\.id)
        if !ids.isEmpty { pending = .uninstall(ids) }
    }

    public func askToUninstall(_ app: InstalledApp) {
        if app.isRemovable { pending = .uninstall([app.id]) }
    }

    public func askToReset(_ app: InstalledApp) {
        if canReset(app) { pending = .reset(app.id) }
    }

    public func askToRemoveSelectedLeftovers() {
        let ids = leftovers.filter { selectedLeftovers.contains($0.id) }.map(\.id)
        if !ids.isEmpty { pending = .leftovers(ids) }
    }

    public func askToRemove(_ leftover: Leftover) {
        pending = .leftovers([leftover.id])
    }

    /// The question the confirmation asks.
    public func question(_ pending: Pending, _ units: ByteUnits) -> (title: String, message: String, action: String) {
        switch pending {
        case .uninstall(let ids):
            let targets = ids.compactMap { report?.app($0) }
            let size = ByteFormat.string(targets.reduce(0) { $0 + selectedBytes($1) }, units: units)
            let title = targets.count == 1
                ? L("Uninstall \(targets[0].name)?")
                : L("Uninstall \(targets.count) apps?")
            var message = L("\(AppsFormat.names(targets.map(\.name))) and the ticked parts, \(size) in all, go to the Trash. You can put them back until you empty it.")
            if takes(targets, \.isYourFiles) { message += Localization.gap + L("That includes files of your own that you ticked.") }
            if takes(targets, \.needsHelper) { message += Localization.gap + L("The ticked files in /Library are deleted at once and cannot be put back.") }
            return (title, message,
                    targets.count == 1 ? L("Uninstall") : L("Uninstall \(targets.count) Apps"))
        case .reset(let id):
            let name = report?.app(id)?.name ?? L("the app")
            return (L("Reset \(name)?"), L("Its data goes to the Trash and \(name) stays. It starts again as new. Your own files are not touched."), L("Reset"))
        case .leftovers(let ids):
            let targets = leftovers.filter { ids.contains($0.id) }
            let size = ByteFormat.string(targets.reduce(0) { $0 + $1.bytes }, units: units)
            return (L("Move \(targets.count) leftovers to the Trash?"),
                    L("\(size) of files whose app is no longer installed. You can put them back until you empty the Trash."),
                    L("Move to Trash"))
        }
    }

    /// Does what was asked, after the user said yes.
    public func confirm(_ pending: Pending) async {
        switch pending {
        case .uninstall(let ids):
            await uninstall(ids.compactMap { report?.app($0) }.map { ($0.id, selectedParts($0)) })
        case .reset(let id):
            if let app = report?.app(id), canReset(app) { await reset(id, parts: selectedParts(app)) }
        case .leftovers(let ids): await removeLeftovers(ids)
        }
    }

    // MARK: - Doing it

    /// What an action on apps or leftovers came to.
    public struct Done: Sendable, Equatable {
        /// The apps or leftovers that are gone, by ID. For a reset, the parts.
        public var gone: Set<String> = []
        public var bytes: Int64 = 0
        public var problems: [String] = []
    }

    /// Uninstalls these apps with these of their parts, whatever is ticked.
    @discardableResult
    public func uninstall(_ wanted: [(id: String, parts: Set<String>)]) async -> Done {
        guard let current = report, !isBusy else { return Done() }
        let jobs = wanted.compactMap { item in
            current.app(item.id).flatMap { $0.isRemovable ? (app: $0, parts: item.parts) : nil }
        }
        let targets = jobs.map(\.app)
        guard !targets.isEmpty else { return Done() }

        var removed = Set(targets.map(\.id))
        var bytes = jobs.reduce(Int64(0)) { sum, job in
            sum + job.app.parts.filter { job.parts.contains($0.id) }.reduce(0) { $0 + $1.bytes }
        }
        var problems: [String] = []
        // In the demo nothing leaves the model.
        if !context.isDemo {
            isWorking = true
            let result = await ApplicationsCleaner(context: context).uninstall(jobs)
            isWorking = false
            removed = result.removedApps
            bytes = result.summary.freedBytes
            problems = result.problems
        }
        let names = targets.filter { removed.contains($0.id) }.map(\.name)
        if let latest = report { report = latest.removingApps(removed) }
        selectedApps.subtract(removed)
        for id in removed { partChoices[id] = nil }
        var message = names.isEmpty ? "" : L("\(AppsFormat.names(names)) moved to the Trash · \(ByteFormat.string(bytes, units: context.settings.value.units)).")
        if !problems.isEmpty { message += (message.isEmpty ? "" : Localization.gap) + problems.joined(separator: Localization.gap) }
        lastResult = message.isEmpty ? nil : message
        return Done(gone: removed, bytes: bytes, problems: problems)
    }

    /// Moves these parts of an app's data to the Trash and leaves the app.
    @discardableResult
    public func reset(_ id: String, parts chosen: Set<String>) async -> Done {
        guard let current = report, let app = current.app(id), app.isRemovable, !isBusy else { return Done() }
        let data = app.parts.filter { $0.isAppData && $0.blocked == nil && chosen.contains($0.id) }
        guard !data.isEmpty else { return Done() }

        var gone = Set(data.map(\.id))
        var bytes = data.reduce(0) { $0 + $1.bytes }
        var problems: [String] = []
        if !context.isDemo {
            isWorking = true
            let result = await ApplicationsCleaner(context: context).reset(app, parts: chosen)
            isWorking = false
            gone = result.removedParts[app.id] ?? []
            bytes = result.summary.freedBytes
            problems = result.problems
        }
        if let latest = report { report = latest.removingParts(gone, of: app.id) }
        partChoices[app.id] = nil
        var message = gone.isEmpty ? "" : L("\(app.name) was reset · \(ByteFormat.string(bytes, units: context.settings.value.units)) of its data moved to the Trash.")
        if !problems.isEmpty { message += (message.isEmpty ? "" : Localization.gap) + problems.joined(separator: Localization.gap) }
        lastResult = message.isEmpty ? nil : message
        return Done(gone: gone, bytes: bytes, problems: problems)
    }

    /// Moves these leftovers to the Trash, whatever is ticked.
    @discardableResult
    public func removeLeftovers(_ ids: [String]) async -> Done {
        guard !isBusy else { return Done() }
        let targets = leftovers.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return Done() }

        var removed = Set(targets.map(\.id))
        var bytes = targets.reduce(0) { $0 + $1.bytes }
        var problems: [String] = []
        if !context.isDemo {
            isWorking = true
            let result = await ApplicationsCleaner(context: context).removeLeftovers(targets)
            isWorking = false
            removed = result.removedLeftovers
            bytes = result.summary.freedBytes
            problems = result.problems
        }
        if let latest = report { report = latest.removingLeftovers(removed) }
        selectedLeftovers.subtract(removed)
        var message = removed.isEmpty ? "" : L("\(removed.count) leftovers moved to the Trash · \(ByteFormat.string(bytes, units: context.settings.value.units)).")
        if !problems.isEmpty { message += (message.isEmpty ? "" : Localization.gap) + problems.joined(separator: Localization.gap) }
        lastResult = message.isEmpty ? nil : message
        return Done(gone: removed, bytes: bytes, problems: problems)
    }

    // MARK: - Updates and Finder

    /// What the button for an update says.
    public func updateActionTitle(_ update: AppUpdate) -> String {
        switch update.action {
        case .openApp: L("Open \(update.name)")
        case .appStore: L("Open App Store")
        case .brew: L("Copy Command")
        }
    }

    /// Sends the user to where the update is installed: the app's own updater, the App
    /// Store, or the Homebrew command on the clipboard. Sauber installs nothing itself.
    public func startUpdate(_ update: AppUpdate) {
        guard !context.isDemo else {
            lastResult = L("This is sample data: nothing was opened.")
            return
        }
        switch update.action {
        case .openApp(let url):
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            lastResult = L("\(update.name) is opening. It offers the update itself, or choose Check for Updates in its menu.")
        case .appStore(let url):
            NSWorkspace.shared.open(url)
            lastResult = nil
        case .brew(let command):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            lastResult = L("Copied. Paste it into Terminal to update \(update.name).")
        }
    }

    public func reveal(_ url: URL) {
        guard !context.isDemo else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// The app's own icon, from its bundle. A sample app has the icon of the same app on this
    /// Mac, if it is installed; nil where there is none, and a lettered stand-in is drawn.
    public func icon(for app: InstalledApp) -> NSImage? {
        if let cached = icons[app.id] { return cached }
        if missingIcons.contains(app.id) { return nil }
        let bundle = context.isDemo ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) : app.url
        guard let bundle else {
            missingIcons.insert(app.id)
            return nil
        }
        let image = NSWorkspace.shared.icon(forFile: bundle.path)
        icons[app.id] = image
        return image
    }
}
