import Observation
import SauberCore
import SwiftUI

/// The model behind Large & Old Files: the files a scan found, which of them are ticked,
/// the filters above the table, and the move to the Trash.
///
/// Nothing is ever ticked for the user. These are the user's own files, and only the user
/// can tell which of them are spare.
@Observable
public final class LargeFilesModel: CleaningSectionModel {
    public let section = SectionID.largeFiles
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: LargeFilesReport?

    /// The ticked files, by id.
    public private(set) var selected: Set<String> = []
    /// The row the inspector explains. Nil means the first row shown.
    public var focusedID: String?

    // The filters above the table. Nil means "as the scan found them".
    public var query = ""
    public var sizeFloor: Int64?
    public var ageFloorDays: Int?
    public var kindFilter: FileKind?

    /// True while files are being moved to the Trash.
    public private(set) var isCleaning = false
    /// How many files the move that is running is about.
    private var moving = 0
    public var isWorking: Bool { isCleaning }
    /// What the last move to the Trash did, for the line at the foot of the screen.
    public private(set) var lastResult: String?
    /// The sample ticks from the mockup have been applied since the sample data was loaded.
    private var sampleTicksApplied = false

    public init(context: AppContext) {
        self.context = context
    }

    // MARK: - What the Overview and the sidebar read

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? {
        phase == .ready && totals.foundBytes > 0
            ? ByteFormat.string(totals.foundBytes, units: context.settings.value.units) : nil
    }

    public var files: [LargeFile] { report?.files ?? [] }

    private var allSelected: Bool { !files.isEmpty && selected.count == files.count }

    /// The size of the ticked files. With everything ticked this is the section's own total,
    /// so the Overview's figures agree with each other.
    public var selectedBytes: Int64 {
        if allSelected { return totals.foundBytes }
        return files.reduce(Int64(0)) { $0 + (selected.contains($1.id) ? $1.bytes : 0) }
    }

    public var selectedItems: Int { allSelected ? max(totals.items, selected.count) : selected.count }

    public var selectionState: CheckState {
        if selected.isEmpty { return .off }
        return allSelected ? .on : .mixed
    }

    /// On ticks every file found, off clears the ticks. Nothing is ticked until the user asks.
    public func setAllSelected(_ on: Bool) {
        guard !isCleaning else { return }
        selected = on ? Set(files.map(\.id)) : []
        lastResult = nil
    }

    // MARK: - Scanning

    public func scan() async {
        guard !phase.isScanning, !isCleaning else { return }
        if context.isDemo {
            loadDemo()
            return
        }
        let before = phase
        phase = .scanning("Looking for large files")
        let (texts, feed) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        async let found = Self.run(LargeFilesScanner(context: context), feed)
        for await text in texts {
            phase = .scanning(text)
        }
        let result = await found
        guard !Task.isCancelled else {
            // A scan that was stopped part-way says nothing about the disk: keep what was there.
            phase = report == nil ? .idle : before
            return
        }
        show(result)
    }

    /// Runs the scan off the main actor and closes the progress feed when it ends.
    private nonisolated static func run(
        _ scanner: LargeFilesScanner, _ feed: AsyncStream<String>.Continuation
    ) async -> LargeFilesReport {
        let report = await scanner.scan { feed.yield($0) }
        feed.finish()
        return report
    }

    public func loadDemo() {
        show(.demo())
        sampleTicksApplied = false
    }

    /// Ticks the three rows the mockup shows ticked. The sample data arrives with nothing
    /// ticked, as a real scan does and as the Overview's mockup shows; the screen calls this
    /// once when it first appears in the demo, so it looks like its own mockup.
    public func applySampleTicks() {
        guard context.isDemo, !sampleTicksApplied, report != nil else { return }
        sampleTicksApplied = true
        selected = LargeFilesReport.demoTicked.intersection(files.map(\.id))
    }

    private func show(_ new: LargeFilesReport) {
        report = new
        // Ticks survive a rescan for files that are still there.
        selected.formIntersection(new.files.map(\.id))
        if context.isDemo { selected = [] }
        sizeFloor = nil
        ageFloorDays = nil
        if let kind = kindFilter, !new.files.contains(where: { $0.kind == kind }) { kindFilter = nil }
        lastResult = nil
        phase = .ready
    }

    // MARK: - The table

    /// The files that pass the filters and the search, largest first.
    public var visibleFiles: [LargeFile] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let oldest = ageFloorDays.map { context.env.now().addingTimeInterval(-Double($0) * 86_400) }
        return files.filter { file in
            if let sizeFloor, file.bytes < sizeFloor { return false }
            if let oldest, file.lastOpened > oldest { return false }
            if let kindFilter, file.kind != kindFilter { return false }
            if !needle.isEmpty, !file.name.lowercased().contains(needle), !file.folder.lowercased().contains(needle) {
                return false
            }
            return true
        }
    }

    public var isFiltered: Bool {
        sizeFloor != nil || ageFloorDays != nil || kindFilter != nil || !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// "41 files · largest first"
    public var countLine: String {
        let count = isFiltered ? visibleFiles.count : max(totals.items, files.count)
        return "\(Fmt.count(count, "file")) · largest first"
    }

    /// The file the inspector explains: the focused row, or the first one shown.
    public var focusedFile: LargeFile? {
        let shown = visibleFiles
        return shown.first { $0.id == focusedID } ?? shown.first
    }

    public func isSelected(_ file: LargeFile) -> Bool { selected.contains(file.id) }

    public func toggle(_ file: LargeFile) {
        guard !isCleaning else { return }
        if selected.remove(file.id) == nil { selected.insert(file.id) }
        lastResult = nil
    }

    // MARK: - Filter menus

    public var sizeOptions: [(id: Int64?, title: String)] {
        let base = report?.minimumBytes ?? context.settings.value.largeFileMinimumBytes
        let units = context.settings.value.units
        let steps = [2, 5, 10].map { base * $0 }
        return [(nil, "Over \(FilePhrases.sizeFloor(base, units: units))")]
            + steps.map { (Optional($0), "Over \(FilePhrases.sizeFloor($0, units: units))") }
    }

    public var ageOptions: [(id: Int?, title: String)] {
        let base = report?.minimumDays ?? context.settings.value.oldFileMinimumDays
        let steps = [730, 1095, 1825].filter { $0 > base }
        return [(nil, "Unopened for \(FilePhrases.ageCounted(days: base))")]
            + steps.map { (Optional($0), "Unopened for \(FilePhrases.ageCounted(days: $0))") }
    }

    public var kindOptions: [(id: FileKind?, title: String)] {
        let present = Set(files.map(\.kind))
        let kinds = FileKind.allCases.filter { present.contains($0) }.sorted { $0.title < $1.title }
        return [(nil, "All kinds")] + kinds.map { (Optional($0), $0.title) }
    }

    // MARK: - Sentences

    public var summaryFigure: String {
        ByteFormat.string(totals.foundBytes, units: context.settings.value.units)
    }

    /// The sentence beside the big figure.
    public var summaryText: String {
        guard let report else {
            return phase.isScanning ? "Looking for big files you have not opened in a long time."
                : "Not scanned yet."
        }
        let size = FilePhrases.sizeFloor(report.minimumBytes, units: context.settings.value.units)
        let age = FilePhrases.age(days: report.minimumDays)
        guard totals.items > 0 else { return "No files over \(size) have gone unopened for \(age)." }
        return "in \(Fmt.count(totals.items, "file")) over \(size) that you have not opened for \(age). Nothing here is selected for you."
    }

    /// The line at the foot of the screen.
    public var footerNote: String {
        if isCleaning { return "Moving \(Fmt.count(moving, "file")) to the Trash." }
        if let lastResult { return lastResult }
        guard !selected.isEmpty else {
            return files.isEmpty ? "" : "Nothing is selected. Tick the files you no longer need."
        }
        let size = ByteFormat.string(selectedBytes, units: context.settings.value.units)
        let they = selected.count == 1 ? "It goes" : "They go"
        let them = selected.count == 1 ? "it" : "them"
        // A ticked file stays ticked when a filter hides it, so the line says when that is so.
        let shown = Set(visibleFiles.map(\.id))
        let hidden = selected.subtracting(shown).count
        let aside = hidden > 0 ? " (\(ByteFormat.count(hidden)) not shown by the filters)" : ""
        return "\(Fmt.count(selected.count, "file")) selected · \(size)\(aside). \(they) to the Trash, so you can put \(them) back."
    }

    public var trashTitle: String {
        selected.isEmpty ? "Move to Trash" : "Move \(ByteFormat.count(selected.count)) to Trash"
    }

    public var canTrash: Bool { !selected.isEmpty && !isCleaning && !phase.isScanning }

    // MARK: - Moving to the Trash

    /// Moves the ticked files to the Trash, through the engine. In the demo, and with
    /// `dryRun`, the disk is not touched.
    public func cleanSelected(dryRun: Bool) async -> CleanSummary {
        await clean(ids: selected, dryRun: dryRun)
    }

    /// Moves these files to the Trash, whatever is ticked. Other ticks stay as they are.
    public func clean(ids: Set<String>, dryRun: Bool = false) async -> CleanSummary {
        let chosen = files.filter { ids.contains($0.id) }
        guard !chosen.isEmpty, !isCleaning, !phase.isScanning else { return .nothing }

        if context.isDemo {
            let outcomes = chosen.map {
                CleanOutcome(id: $0.id, section: .largeFiles, title: $0.name, freedBytes: $0.bytes, removedItems: 1)
            }
            let summary = CleanSummary(
                freedBytes: chosen.reduce(Int64(0)) { $0 + $1.bytes }, removedItems: chosen.count, outcomes: outcomes,
                dryRun: dryRun)
            if !dryRun {
                finish(
                    removing: Set(chosen.map(\.id)), moved: chosen.count, summary: summary, failures: 0, changed: [])
            }
            return summary
        }

        isCleaning = !dryRun
        moving = chosen.count
        // A file that changed since the scan is not the one the user ticked: it stays.
        let report = report
        let removal = await Task.detached { report?.removal(of: ids) }.value ?? (requests: [], changed: [])
        let summary = await context.engine.run(removal.requests, dryRun: dryRun, logTitle: "Large & Old Files")
        guard !dryRun else { return summary }

        // Only what really left its place comes off the list, and only what Sauber was asked
        // to move counts as moved: a file may have vanished on its own since the scan.
        let gone = await Task.detached { Set(chosen.filter { !FSScan.exists($0.url) }.map(\.id)) }.value
        isCleaning = false
        let moved = gone.intersection(removal.requests.map(\.id))
        finish(
            removing: gone, moved: moved.count, summary: summary, failures: chosen.count - gone.count,
            changed: removal.changed)
        return summary
    }

    /// What the "Move to Trash" button does.
    public func moveSelectedToTrash() async {
        _ = await cleanSelected(dryRun: false)
    }

    private func finish(
        removing gone: Set<String>, moved: Int, summary: CleanSummary, failures: Int, changed: [String]
    ) {
        let size = ByteFormat.string(summary.freedBytes, units: context.settings.value.units)
        report?.remove(gone)
        selected.subtract(gone)
        if let focusedID, gone.contains(focusedID) { self.focusedID = nil }
        var text = moved == 0 ? "Nothing was moved."
            : "\(Fmt.count(moved, "file")) moved to the Trash · \(size). Put \(moved == 1 ? "it" : "them") back from there if you change your mind."
        if failures > 0 {
            let why = summary.outcomes.compactMap { $0.skipped ?? $0.failures.first }.first
                ?? changed.first.map { "\($0) has changed since the scan" }
            text += " \(Fmt.count(failures, "file")) could not be moved" + (why.map { ": \($0)." } ?? ".")
        }
        lastResult = text
    }
}
