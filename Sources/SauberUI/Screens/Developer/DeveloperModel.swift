import Observation
import SauberCore
import SwiftUI

/// The model behind the Developer screen: the last scan, how much of each row is selected,
/// and the clean.
@Observable
public final class DeveloperModel: CleaningSectionModel {
    public let section = SectionID.developer
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: DeveloperReport?
    /// How much of each row is selected, by the row's ID.
    public private(set) var selection: [String: DeveloperSelection] = [:]
    /// Rows the user turned off or down, by ID, with what they left selected. A rescan never
    /// selects more of them than that.
    private var limits: [String: DeveloperSelection] = [:]
    /// The user turned the whole section off, so what a rescan finds for the first time stays
    /// off too.
    private var isTurnedOff = false
    /// "Stale only" or "Everything": what Sauber selects on its own.
    public private(set) var scope: SauberSettings.DeveloperScope
    /// True while a clean started here or from the Overview is running.
    public private(set) var isCleaning = false
    public var isWorking: Bool { isCleaning }
    public private(set) var cleanProgress: CleanProgress?
    /// Stop was asked for; the item in hand is being finished.
    public private(set) var isStopping = false
    /// The last clean was stopped before it got to everything.
    public private(set) var lastCleanWasStopped = false
    @ObservationIgnored private var cleanStop: CleanStop?
    /// Something was removed since the last scan, so the rows no longer say what is there.
    public private(set) var isOutdated = false
    /// What the last clean did, until the next scan result replaces the rows.
    public private(set) var lastClean: CleanSummary?

    public init(context: AppContext) {
        self.context = context
        self.scope = context.settings.value.developerScope
    }

    // MARK: - What the Overview and the sidebar read

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }

    /// The found size, once there is a scan to speak of.
    public var sidebarBadge: String? {
        guard report != nil, phase == .ready, totals.foundBytes > 0 else { return nil }
        return ByteFormat.string(totals.foundBytes, units: context.settings.value.units)
    }

    public var groups: [DeveloperGroup] { report?.groups ?? [] }
    public var isBusy: Bool { phase.isScanning || isCleaning }

    // MARK: - Scan

    public func scan() async {
        guard !isBusy else { return }
        if context.isDemo {
            loadDemo()
            return
        }
        let before = phase
        phase = .scanning("")
        lastClean = nil
        let found = await DeveloperScanner(context: context).scan { [weak self] what in
            Task { @MainActor in self?.noteProgress(what) }
        }
        // A scan that was stopped has measured only part of what is there.
        guard !Task.isCancelled else {
            phase = before
            return
        }
        show(found)
    }

    public func loadDemo() {
        limits = [:]
        isTurnedOff = false
        // An ordinary Mac has nothing of this, so there is nothing to show.
        show(context.env.isDeveloperDemo ? .demo() : DeveloperReport(groups: [], scope: .staleOnly))
    }

    private func noteProgress(_ what: String) {
        if phase.isScanning { phase = .scanning(what) }
    }

    /// Takes a new report and selects what Sauber selects, minus what the user turned off. The
    /// scope is read from Settings now: it may have changed while the scan ran.
    private func show(_ found: DeveloperReport) {
        scope = context.settings.value.developerScope
        report = Self.scoped(found, scope)
        selection = ownSelection()
        isOutdated = false
        phase = .ready
    }

    private static func scoped(_ report: DeveloperReport, _ scope: SauberSettings.DeveloperScope) -> DeveloperReport {
        var report = report
        report.scope = scope
        report.retotal()
        return report
    }

    /// What Sauber selects on its own in the current report, within the user's limits.
    private func ownSelection() -> [String: DeveloperSelection] {
        guard let report, !isTurnedOff else { return [:] }
        var selection = report.defaultSelection()
        for (id, limit) in limits {
            if let own = selection[id], Self.rank(limit) < Self.rank(own) { selection[id] = limit }
        }
        return selection
    }

    private static func rank(_ selection: DeveloperSelection) -> Int {
        switch selection {
        case .nothing: 0
        case .stale: 1
        case .all: 2
        }
    }

    // MARK: - Selection

    public var selectedBytes: Int64 { report?.selectedBytes(selection) ?? 0 }
    public var selectedItems: Int { report?.selectedItems(selection) ?? 0 }
    /// The part of what is selected that is on another disk than the startup disk: a
    /// virtual machine on an external drive. Clearing it wins no space on the Mac.
    public var selectedBytesOnOtherDisks: Int64 {
        guard let report else { return 0 }
        return report.selectedBytes(selection) - report.selectedStartupBytes(selection)
    }

    public var selectionState: CheckState {
        let selected = selectedBytes
        if selected == 0 { return .off }
        return selected - selectedBytesOnOtherDisks < totals.foundBytes ? .mixed : .on
    }

    /// On: back to what Sauber selects for you. Off: nothing selected.
    public func setAllSelected(_ on: Bool) {
        guard let report, !isCleaning else { return }
        isTurnedOff = !on
        limits = on ? [:] : Dictionary(uniqueKeysWithValues: report.rows.map { ($0.id, .nothing) })
        selection = ownSelection()
    }

    public func selection(of row: DeveloperRow) -> DeveloperSelection {
        row.normalized(selection[row.id] ?? .nothing)
    }

    public func checkState(of row: DeveloperRow) -> CheckState {
        switch row.coverage(selection[row.id] ?? .nothing) {
        case .nothing: .off
        case .part: .mixed
        case .whole: .on
        }
    }

    /// A click on a row's checkbox: nothing, the stale part, all of it, and round again.
    public func toggle(_ row: DeveloperRow) {
        guard !isCleaning, row.blocked == nil else { return }
        let chosen = row.nextSelection(after: selection[row.id] ?? .nothing)
        selection[row.id] = chosen
        // Less than Sauber selects on its own is remembered. More is for this time only.
        let own = row.defaultSelection(scope: report?.scope ?? scope)
        limits[row.id] = chosen == .nothing || Self.rank(chosen) < Self.rank(own) ? chosen : nil
        if chosen != .nothing { isTurnedOff = false }
        lastClean = nil
    }

    /// The size selected in one area, and the area's whole size.
    public func figures(of group: DeveloperGroup) -> (selected: Int64, total: Int64) {
        (group.rows.reduce(0) { $0 + $1.bytes(selection[$1.id] ?? .nothing) }, group.totalBytes)
    }

    /// Rows that hold data and are selected. The screen asks before it removes these.
    public var selectedRowsHoldingData: [DeveloperRow] {
        (report?.rows ?? []).filter { $0.holdsData && $0.bytes(selection[$0.id] ?? .nothing) > 0 }
    }

    /// Follows the scope set in the title bar or in Settings: the totals are worked out
    /// again and the selection goes back to what that scope selects.
    public func applyScope(_ new: SauberSettings.DeveloperScope) {
        scope = new
        guard let report, report.scope != new, !isCleaning else { return }
        self.report = Self.scoped(report, new)
        limits = [:]
        isTurnedOff = false
        selection = ownSelection()
    }

    /// Catches up with a scope that was changed in Settings while this section was not on
    /// screen, right before a clean. The user pressed Clean on the figures of the old scope,
    /// so "Stale only" takes out what it leaves alone, and "Everything" adds nothing yet.
    private func followSettings() {
        let new = context.settings.value.developerScope
        guard let report, report.scope != new else { return }
        scope = new
        self.report = Self.scoped(report, new)
        guard new == .staleOnly else { return }
        for row in report.rows where row.freshIsSafe {
            let chosen = selection[row.id] ?? .nothing, own = row.defaultSelection(scope: new)
            if Self.rank(own) < Self.rank(chosen) { selection[row.id] = own }
        }
    }

    // MARK: - Clean

    /// Removes what is selected. With `dryRun` nothing is changed. In the demo only the
    /// model changes.
    public func cleanSelected(dryRun: Bool) async -> CleanSummary {
        guard !isBusy else { return .nothing }
        followSettings()
        guard let report else { return .nothing }
        if context.isDemo {
            return cleanDemo(report, selection, dryRun: dryRun)
        }
        return await clean(report, selection, dryRun: dryRun)
    }

    /// Removes this much of these rows, whatever is ticked. The ticks stay as they are.
    public func clean(_ chosen: [String: DeveloperSelection]) async -> CleanSummary {
        guard !isBusy, let report else { return .nothing }
        if context.isDemo {
            let ticks = selection
            defer { selection = ticks.filter { self.report?.row($0.key) != nil } }
            return cleanDemo(report, chosen, dryRun: false)
        }
        return await clean(report, chosen, dryRun: false)
    }

    private func clean(
        _ report: DeveloperReport, _ chosen: [String: DeveloperSelection], dryRun: Bool
    ) async -> CleanSummary {
        if !dryRun {
            isCleaning = true
            isStopping = false
            lastCleanWasStopped = false
        }
        defer {
            if !dryRun {
                isCleaning = false
                isOutdated = true
                cleanProgress = nil
                lastCleanWasStopped = isStopping
                isStopping = false
                cleanStop = nil
            }
        }
        let stop = CleanStop()
        if !dryRun { cleanStop = stop }
        let summary = await DeveloperCleaner(context: context).clean(report, selection: chosen, dryRun: dryRun, stop: stop) { [weak self] p in
            guard !dryRun else { return }
            Task { @MainActor in
                if self?.isCleaning == true { self?.cleanProgress = p }
            }
        }
        if !dryRun, !isStopping { forget(summary) }
        return summary
    }

    /// Stops the clean after the folder or the command in hand, which is finished and never
    /// cut short. What is removed stays removed; the rest stays where it is.
    public func stopCleaning() {
        guard isCleaning, !isStopping else { return }
        isStopping = true
        cleanStop?.stop()
    }

    /// Takes the parts that were removed without a hitch out of the report, so nothing that is
    /// gone is counted or offered until the next scan. What was skipped or failed stays, and
    /// stays selected.
    private func forget(_ summary: CleanSummary) {
        // A clean that was stopped does not say what it did not get to.
        guard !Task.isCancelled, let report else { return }
        let gone = summary.outcomes.filter { $0.skipped == nil && $0.failures.isEmpty }.map(\.id)
        self.report = report.removing(partIDs: Set(gone))
    }

    /// The Clean button of the Developer screen: removes what is selected, then looks at
    /// the disk again.
    public func clean() async {
        guard !isBusy, selectedBytes > 0 else { return }
        let summary = await cleanSelected(dryRun: false)
        if !context.isDemo { await scan() }
        lastClean = summary
    }

    /// The demo's clean: the selected parts leave the model, the disk is not touched.
    private func cleanDemo(_ report: DeveloperReport, _ chosen: [String: DeveloperSelection], dryRun: Bool) -> CleanSummary {
        let parts = report.selectedParts(chosen)
        let summary = CleanSummary(
            freedBytes: parts.reduce(0) { $0 + $1.bytes }, removedItems: parts.reduce(0) { $0 + $1.items },
            outcomes: parts.map {
                CleanOutcome(id: $0.id, section: .developer, title: $0.title, freedBytes: $0.bytes, removedItems: $0.items)
            },
            seconds: 0, dryRun: dryRun)
        guard !dryRun else { return summary }
        let left = report.removing(partIDs: Set(parts.map(\.id)))
        self.report = left
        // What was selected is gone; what is left starts unselected.
        selection = [:]
        return summary
    }
}
