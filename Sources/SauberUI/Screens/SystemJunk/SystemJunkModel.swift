import AppKit
import Observation
import SauberCore
import SwiftUI

/// The model behind the System Junk screen: the last report, which rows are selected, the
/// row the inspector explains, and the actions (scan, clean, reveal, exclude).
@Observable
public final class SystemJunkModel: CleaningSectionModel {
    public let section = SectionID.systemJunk
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: SystemJunkReport?

    /// The rows that are selected, by ID. Only rows that can be cleaned are ever in here.
    public private(set) var selection: Set<String> = []
    /// Rows the user turned off. They stay off when the section is scanned again.
    private var turnedOff: Set<String> = []
    /// The kinds that have been measured. All five once a scan has finished.
    public private(set) var measuredKinds: Set<SystemJunkKindID> = []

    /// The kind whose rows the table shows.
    public var selectedKind: SystemJunkKindID = .logs
    /// The row the inspector explains. Nil means the first row of the table.
    public var inspectedID: String?
    /// What is typed in the search field. While it is not empty the table shows the
    /// matching rows of every kind.
    public var query = ""

    public private(set) var isCleaning = false
    public var isWorking: Bool { isCleaning }
    public private(set) var cleanProgress: CleanProgress?
    /// Stop was asked for; the item in hand is being finished.
    public private(set) var isStopping = false
    /// The last clean was stopped before it got to everything.
    public private(set) var lastCleanWasStopped = false
    @ObservationIgnored private var cleanStop: CleanStop?
    /// What the last clean from this screen did, for the line at the foot.
    public private(set) var lastClean: CleanSummary?

    public init(context: AppContext) {
        self.context = context
    }

    // MARK: - What the Overview and the sidebar read

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? SystemJunkReport.defaultHeadline }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? {
        phase == .ready && totals.foundBytes > 0
            ? ByteFormat.string(totals.foundBytes, units: context.settings.value.units) : nil
    }

    // MARK: - Scan

    /// Looks at the disk, one kind after the other, and shows each kind as soon as it has
    /// been measured. Changes nothing. When it is stopped, the last complete result comes
    /// back; the first scan has none, so it keeps what it measured until then.
    public func scan() async {
        guard !phase.isScanning, !isCleaning else { return }
        if context.isDemo {
            loadDemo()
            return
        }
        let complete = measuredKinds.count == SystemJunkKindID.allCases.count ? report : nil
        lastClean = nil
        measuredKinds = []
        phase = .scanning("~/Library/Logs")
        let scanner = SystemJunkScanner(context: context)
        let survey = await scanner.survey()
        if Task.isCancelled {
            stop(backTo: complete)
            return
        }

        var kinds: [SystemJunkKind] = []
        show(SystemJunkReport(kinds: kinds), complete: false)
        for kind in SystemJunkKindID.allCases {
            if Task.isCancelled { break }
            phase = .scanning(scanner.activity(kind, survey: survey))
            let found = await scanner.scan(kind, survey: survey)
            if Task.isCancelled { break }
            kinds.append(found)
            measuredKinds.insert(kind)
            show(SystemJunkReport(kinds: kinds), complete: false)
        }
        let found = Task.isCancelled ? nil : await scanner.report(kinds: kinds, survey: survey)
        guard let found, !Task.isCancelled else {
            stop(backTo: complete)
            return
        }
        show(found)
        phase = .ready
    }

    /// Ends a scan that was stopped. A part of the figures must not pass for all of them, so
    /// the complete result from before is shown again, minus what was turned off meanwhile.
    /// Without one the kinds measured so far stay, and the rest reads "not scanned".
    private func stop(backTo complete: SystemJunkReport?) {
        if let complete {
            show(complete, complete: false)
            measuredKinds = Set(SystemJunkKindID.allCases)
        } else if measuredKinds.isEmpty {
            report = nil
            selection = []
        }
        phase = measuredKinds.isEmpty ? .idle : .ready
    }

    public func loadDemo() {
        lastClean = nil
        turnedOff = []
        measuredKinds = Set(SystemJunkKindID.allCases)
        show(.demo())
        phase = .ready
    }

    /// Takes a new report and selects what Sauber selects, minus what the user turned off.
    /// A report that is still being put together does not make the model forget what was
    /// turned off in kinds that are yet to come.
    private func show(_ new: SystemJunkReport, complete: Bool = true) {
        report = new
        let ids = Set(new.items.map(\.id))
        if complete { turnedOff.formIntersection(ids) }
        selection = Set(new.items.filter { $0.selected && $0.isCleanable }.map(\.id)).subtracting(turnedOff)
        if let inspectedID, !ids.contains(inspectedID) { self.inspectedID = nil }
    }

    // MARK: - Selection

    /// Every row that can be cleaned now.
    private var cleanable: [SystemJunkItem] { report?.items.filter(\.isCleanable) ?? [] }
    private var selectedRows: [SystemJunkItem] { cleanable.filter { selection.contains($0.id) } }

    public var selectedBytes: Int64 { selectedRows.reduce(0) { $0 + $1.bytes } }
    public var selectedItems: Int { selectedRows.reduce(0) { $0 + $1.entries } }
    /// How many kinds have at least one selected row.
    public var selectedKinds: Int { Set(selectedRows.map(\.kind)).count }

    public var selectionState: CheckState { Self.state(of: cleanable, in: selection) }
    public var allSelected: Bool { selectionState == .on }

    public func setAllSelected(_ on: Bool) {
        guard !isCleaning else { return }
        if on {
            turnedOff = []
            selection = Set(cleanable.filter(\.selected).map(\.id))
        } else {
            turnedOff = Set(cleanable.map(\.id))
            selection = []
        }
        lastClean = nil
    }

    public func isSelected(_ item: SystemJunkItem) -> Bool { selection.contains(item.id) }

    public func state(of kind: SystemJunkKindID) -> CheckState {
        Self.state(of: report?[kind].cleanable ?? [], in: selection)
    }

    public func toggle(_ item: SystemJunkItem) {
        guard item.isCleanable, !isCleaning else { return }
        set([item], selected: !selection.contains(item.id))
    }

    /// Selects the whole kind, or clears it when all of it was selected.
    public func toggle(_ kind: SystemJunkKindID) {
        guard !isCleaning, let rows = report?[kind].cleanable, !rows.isEmpty else { return }
        set(rows, selected: state(of: kind) != .on)
    }

    private func set(_ rows: [SystemJunkItem], selected: Bool) {
        let ids = rows.map(\.id)
        if selected {
            selection.formUnion(ids)
            turnedOff.subtract(ids)
        } else {
            selection.subtract(ids)
            turnedOff.formUnion(ids)
        }
        lastClean = nil
    }

    private static func state(of rows: [SystemJunkItem], in selection: Set<String>) -> CheckState {
        let on = rows.filter { selection.contains($0.id) }.count
        if on == 0 { return .off }
        return on == rows.count ? .on : .mixed
    }

    // MARK: - What the table and the inspector show

    public var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The rows of the selected kind, or while searching, the matching rows of every kind.
    public var visibleItems: [SystemJunkItem] {
        guard let report else { return [] }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return report[selectedKind].items }
        return report.items.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.evidence.localizedCaseInsensitiveContains(q)
        }
    }

    /// The row the inspector explains: the one that was clicked, or the first in the table.
    public var inspected: SystemJunkItem? {
        let rows = visibleItems
        return rows.first { $0.id == inspectedID } ?? rows.first
    }

    public func select(_ kind: SystemJunkKindID) {
        selectedKind = kind
        inspectedID = nil
        query = ""
    }

    // MARK: - Clean

    /// Removes what is selected, through the clean engine. With `dryRun` nothing is changed
    /// and the summary says what a real run would free.
    public func cleanSelected(dryRun: Bool) async -> CleanSummary {
        await clean(selectedRows, dryRun: dryRun)
    }

    /// Removes these rows, whatever is ticked. The ticks of other rows stay as they are.
    public func clean(ids: Set<String>) async -> CleanSummary {
        let rows = cleanable.filter { ids.contains($0.id) }
        if context.isDemo {
            guard var new = report, !rows.isEmpty else { return .nothing }
            for kind in SystemJunkKindID.allCases { new[kind].items.removeAll { ids.contains($0.id) } }
            replaceKeepingTicks(new)
            return CleanSummary(
                freedBytes: rows.reduce(0) { $0 + $1.bytes }, removedItems: rows.reduce(0) { $0 + $1.entries })
        }
        return await clean(rows, dryRun: false)
    }

    private func clean(_ rows: [SystemJunkItem], dryRun: Bool) async -> CleanSummary {
        guard !context.isDemo, !isCleaning, !phase.isScanning, !rows.isEmpty else { return .nothing }
        isCleaning = true
        isStopping = false
        lastCleanWasStopped = false
        defer {
            isCleaning = false
            cleanProgress = nil
            lastCleanWasStopped = isStopping
            isStopping = false
            cleanStop = nil
        }
        let scanner = SystemJunkScanner(context: context)
        let plan = await scanner.cleanRequests(for: rows)
        let stop = CleanStop()
        cleanStop = stop
        var summary = await context.engine.run(plan.requests, dryRun: dryRun, logTitle: L("Clean System Junk"), stop: stop) { progress in
            Task { @MainActor in self.noteProgress(progress) }
        }
        summary.outcomes += plan.held
        for row in rows where row.source == .helper && !isStopping {
            let outcome = await scanner.cleanSystemFolders(row, dryRun: dryRun)
            summary.freedBytes += outcome.freedBytes
            summary.removedItems += outcome.removedItems
            summary.outcomes.append(outcome)
        }
        if !dryRun, !isStopping { forget(rows, after: summary) }
        return summary
    }

    /// Stops the clean after the item in hand. What is removed stays removed; the rest stays
    /// where it is.
    public func stopCleaning() {
        guard isCleaning, !isStopping else { return }
        isStopping = true
        cleanStop?.stop()
    }

    /// Takes the rows that were cleaned without a hitch out of the list, so nothing that is
    /// gone is counted or offered until the next scan. What was skipped or failed stays.
    private func forget(_ rows: [SystemJunkItem], after summary: CleanSummary) {
        // A clean that was stopped does not say what it did not get to.
        guard !Task.isCancelled, var new = report else { return }
        let gone = rows.filter { row in
            let own = summary.outcomes.filter { $0.id == row.id || $0.id.hasPrefix(row.id + "#") }
            return !own.isEmpty && own.allSatisfy { $0.skipped == nil && $0.failures.isEmpty }
        }
        let ids = Set(gone.map(\.id))
        for kind in SystemJunkKindID.allCases {
            new[kind].items.removeAll { ids.contains($0.id) }
        }
        replaceKeepingTicks(new)
    }

    /// Takes a report with fewer rows. What was ticked and is still there stays ticked, also
    /// where Sauber would not have ticked it by itself.
    private func replaceKeepingTicks(_ new: SystemJunkReport) {
        report = new
        let ids = Set(new.items.map(\.id))
        selection.formIntersection(ids)
        if let inspectedID, !ids.contains(inspectedID) { self.inspectedID = nil }
    }

    private func noteProgress(_ progress: CleanProgress) {
        if isCleaning { cleanProgress = progress }
    }

    /// The Clean button of this screen: removes what is selected, then looks again, so the
    /// list shows what is really left.
    public func clean() async {
        guard selectedBytes > 0, !isCleaning, !phase.isScanning else { return }
        if context.isDemo {
            cleanInDemo()
            return
        }
        let summary = await cleanSelected(dryRun: false)
        await scan()
        lastClean = summary
    }

    /// In the demo a clean only takes the selected rows out of the list.
    func cleanInDemo() {
        guard var new = report else { return }
        let summary = CleanSummary(freedBytes: selectedBytes, removedItems: selectedItems)
        let gone = selection
        for kind in SystemJunkKindID.allCases {
            new[kind].items.removeAll { gone.contains($0.id) }
        }
        show(new)
        lastClean = summary
    }

    /// What the last clean left alone and why, in one sentence, or nil if it left nothing.
    public var lastCleanRemarks: String? {
        guard let lastClean else { return nil }
        let skipped = lastClean.outcomes.compactMap(\.skipped)
        let failed = lastClean.outcomes.filter { !$0.failures.isEmpty }.count
        var parts: [String] = []
        if let first = skipped.first {
            parts.append(L("\(skipped.count) items were skipped: \(first), and more."))
        }
        if failed > 0 {
            parts.append(L("\(failed) items could not be removed completely."))
        }
        return parts.isEmpty ? nil : parts.joined(separator: Localization.gap)
    }

    // MARK: - Reveal and exclude

    public func canReveal(_ item: SystemJunkItem) -> Bool { !item.places.isEmpty }

    /// Shows the row's folder in Finder. A folded row opens the folder its things are in.
    public func reveal(_ item: SystemJunkItem) {
        guard !context.isDemo else { return }
        let places = item.places.filter { FSScan.exists($0) }
        guard let first = places.first else { return }
        if item.isFolded || item.source == .helper {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: first.path)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(places)
        }
    }

    /// Adds the row's places to the exclusions in Settings and takes the row out of the
    /// list. Scans skip excluded places from then on.
    public func exclude(_ item: SystemJunkItem, settings: SettingsModel) {
        guard item.canBeExcluded, !isCleaning, var new = report else { return }
        let paths = item.places.map { context.env.display($0) }
        var exclusions = settings.value.exclusions
        for path in paths where !exclusions.contains(path) { exclusions.append(path) }
        settings.value.exclusions = exclusions
        // The same folder can hold another row's place: an updater's downloads inside an
        // app's cache. They are excluded with it.
        let claims = SystemJunkClaims(item.places)
        for kind in SystemJunkKindID.allCases {
            new[kind].items.removeAll { row in
                row.id == item.id || (!row.isFolded && !row.places.isEmpty && row.places.allSatisfy(claims.covers))
            }
        }
        show(new)
    }
}
