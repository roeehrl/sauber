import Observation
import SauberCore
import SwiftUI

/// The model behind Duplicates: the sets a scan found, which copy of each stays, which
/// copies are ticked to go, and the move to the Trash.
///
/// The section is scanned when it is opened, not with the Overview's scan, because reading
/// whole files to compare them takes longer than everything else Sauber does.
@Observable
public final class DuplicatesModel: SectionModel {
    /// The two lists the screen switches between.
    public enum Tab: Hashable, Sendable { case exact, similar }

    /// One line of the sets table: a set, or the fold that stands for the sets below it.
    public struct Row: Identifiable {
        public enum Content {
            case set(DuplicateSet)
            case more(sets: [DuplicateSet])
        }

        public let id: String
        public let content: Content
    }

    public let section = SectionID.duplicates
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: DuplicatesReport?

    public var tab: Tab = .exact
    /// Which copy stays and which go, for the identical files and for the similar photos.
    public private(set) var exactPlan = DuplicatePlan()
    public private(set) var similarPlan = DuplicatePlan()
    /// The rule that picks the copy that stays.
    public private(set) var keepRule: SauberSettings.KeepDuplicate
    /// The set the inspector shows, per tab. Nil means the first one.
    private var focused: [Tab: String] = [:]
    /// The folded sets are shown, per tab.
    private var unfolded: Set<Tab> = []

    /// True while copies are being moved to the Trash.
    public private(set) var isCleaning = false
    /// How many copies the move that is running is about.
    private var moving = 0
    public var isWorking: Bool { isCleaning }
    /// What the last move to the Trash, or a stopped scan, has to say.
    public private(set) var lastResult: String?
    private var scanTask: Task<Void, Never>?

    /// How many sets the table lists before it folds the rest into one row.
    public static let foldAfter = 9

    public init(context: AppContext) {
        self.context = context
        self.keepRule = context.settings.value.keepDuplicate
    }

    // MARK: - What the sidebar and the Overview read

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? { nil }

    // MARK: - Scanning

    /// Starts a scan that `stopScan` can end. The screen calls this when it is opened.
    public func startScan() {
        guard !phase.isScanning, !isCleaning else { return }
        scanTask = Task { [weak self] in
            await self?.scan()
        }
    }

    public func stopScan() {
        scanTask?.cancel()
    }

    public func scan() async {
        guard !phase.isScanning, !isCleaning else { return }
        if context.isDemo {
            loadDemo()
            return
        }
        keepRule = context.settings.value.keepDuplicate
        lastResult = nil
        phase = .scanning(L("Listing files"))
        let (texts, feed) = AsyncStream<String>.makeStream(bufferingPolicy: .bufferingNewest(1))
        async let found = Self.run(DuplicatesScanner(context: context), feed)
        for await text in texts {
            phase = .scanning(text)
        }
        let result = await found
        guard !Task.isCancelled else {
            // A stopped scan has compared only some of the files: show what was there before.
            phase = report == nil ? .idle : .ready
            lastResult = L("The scan was stopped.")
            return
        }
        show(result)
    }

    /// Runs the scan off the main actor and closes the progress feed when it ends.
    private nonisolated static func run(
        _ scanner: DuplicatesScanner, _ feed: AsyncStream<String>.Continuation
    ) async -> DuplicatesReport {
        let report = await scanner.scan { feed.yield($0) }
        feed.finish()
        return report
    }

    public func loadDemo() {
        keepRule = context.settings.value.keepDuplicate
        show(.demo())
    }

    private func show(_ new: DuplicatesReport) {
        var new = new
        // The report's totals follow the rule that is in force now.
        if new.keep != keepRule {
            new = .found(
                exact: new.exact, similar: new.similar, keep: keepRule, unreadable: new.unreadable,
                photosSkipped: new.photosSkipped)
        }
        report = new
        exactPlan = DuplicatePlan(sets: new.exact, keep: keepRule)
        similarPlan = DuplicatePlan(sets: new.similar, keep: keepRule)
        focused = [:]
        unfolded = []
        lastResult = nil
        phase = .ready
    }

    // MARK: - The table

    public var exactSets: [DuplicateSet] { report?.exact ?? [] }
    public var similarSets: [DuplicateSet] { report?.similar ?? [] }
    public var sets: [DuplicateSet] { tab == .exact ? exactSets : similarSets }
    public var plan: DuplicatePlan { tab == .exact ? exactPlan : similarPlan }

    /// The lines of the table: the first sets, then one fold for the rest until it is opened.
    public var rows: [Row] {
        let all = sets
        guard !unfolded.contains(tab), all.count > Self.foldAfter + 1 else {
            return all.map { Row(id: $0.id, content: .set($0)) }
        }
        return all.prefix(Self.foldAfter).map { Row(id: $0.id, content: .set($0)) }
            + [Row(id: "more", content: .more(sets: Array(all.dropFirst(Self.foldAfter))))]
    }

    /// Opens the fold.
    public func showAll() {
        unfolded.insert(tab)
    }

    /// The set the inspector shows: the focused one, or the first.
    public var focusedSet: DuplicateSet? {
        let all = sets
        return all.first { $0.id == focused[tab] } ?? all.first
    }

    public func focus(_ set: DuplicateSet) {
        focused[tab] = set.id
    }

    /// The tick beside a set: on when every copy but the kept one goes.
    public func state(of set: DuplicateSet) -> CheckState {
        switch plan.coverage(of: set) {
        case .none: .off
        case .some: .mixed
        case .all: .on
        }
    }

    /// The tick beside the fold: what the sets inside it have in common.
    public func state(of sets: [DuplicateSet]) -> CheckState {
        let states = Set(sets.map { state(of: $0) })
        if states == [.on] { return .on }
        return states == [.off] || states.isEmpty ? .off : .mixed
    }

    public func toggle(_ set: DuplicateSet) {
        let on = plan.coverage(of: set) == .none
        edit { $0.setRemoving(on, in: set) }
        // Sauber proposes nothing here, so show what the tick just took in, and why.
        if on, !isCleaning, let keptID = plan.keptID(in: set), set.defaultRemovals(keeping: keptID).isEmpty { focus(set) }
    }

    /// Ticks or clears the sets inside the fold. The user cannot see them, so ticking takes
    /// only what Sauber proposes. Where it proposes nothing, the fold opens instead.
    public func toggle(_ sets: [DuplicateSet]) {
        let on = state(of: sets) == .off
        edit { plan in
            for set in sets {
                if on { plan.markProposed(in: set) } else { plan.setRemoving(false, in: set) }
            }
        }
        if on, state(of: sets) == .off { showAll() }
    }

    public func toggle(_ copy: DuplicateCopy, in set: DuplicateSet) {
        edit { $0.toggle(copy, in: set) }
    }

    /// Makes the next copy of the focused set the one that stays.
    public func swapFocused() {
        guard let set = focusedSet else { return }
        edit { $0.swap(in: set) }
    }

    /// Applies a rule to every set and goes back to what Sauber proposes under it.
    public func setKeepRule(_ rule: SauberSettings.KeepDuplicate) {
        // A move to the Trash that is running was built on the rule in force now.
        guard !isCleaning else { return }
        guard rule != keepRule || report?.keep != rule else { return }
        keepRule = rule
        guard let old = report else { return }
        report = .found(
            exact: old.exact, similar: old.similar, keep: rule, unreadable: old.unreadable,
            photosSkipped: old.photosSkipped)
        exactPlan = DuplicatePlan(sets: old.exact, keep: rule)
        similarPlan = DuplicatePlan(sets: old.similar, keep: rule)
        lastResult = nil
    }

    private func edit(_ change: (inout DuplicatePlan) -> Void) {
        guard !isCleaning else { return }
        if tab == .exact { change(&exactPlan) } else { change(&similarPlan) }
        lastResult = nil
    }

    // MARK: - Figures and sentences

    private var units: ByteUnits { context.settings.value.units }

    /// How many copies are ticked in the list that is showing, and what they free.
    public var selection: (copies: Int, bytes: Int64) { plan.selection(in: sets) }

    /// What the list that is showing would free if every spare copy went.
    public var potentialBytes: Int64 {
        let plan = plan
        return sets.reduce(Int64(0)) { $0 + plan.potentialFrees($1) }
    }

    /// The "Frees" column for one or more sets: what the ticked copies give back. With
    /// nothing ticked it is what ticking them would give back, and `isOffer` is true so the
    /// screen can show it quieter.
    public func frees(_ sets: [DuplicateSet]) -> (bytes: Int64, isOffer: Bool) {
        let plan = plan
        if sets.contains(where: { plan.coverage(of: $0) != .none }) {
            return (sets.reduce(Int64(0)) { $0 + plan.frees($1) }, false)
        }
        return (sets.reduce(Int64(0)) { $0 + plan.potentialFrees($1) }, true)
    }

    public var summaryFigure: String {
        CopySize.string(tab == .exact && totals.items > 0 ? totals.foundBytes : potentialBytes, units: units)
    }

    public var summaryText: String {
        switch tab {
        case .exact:
            if exactSets.isEmpty { return L("No file is here more than once.") }
            if totals.items == 0 {
                return L("in copies that share their storage or may be needed where they are. None is selected for you.")
            }
            return L("in copies you do not need. One copy of every file always stays.")
        case .similar:
            if similarSets.isEmpty { return L("No photos that look alike were found.") }
            return L("in photos that look alike. Nothing here is selected for you, and one photo of every set always stays.")
        }
    }

    public var panelTitle: String {
        let n = sets.count
        return tab == .exact ? L("\(n) sets of identical files") : L("\(n) sets of similar photos")
    }

    public var panelNote: String {
        tab == .exact ? L("Compared byte for byte") : L("Compared by what they show")
    }

    public var panelCount: String {
        guard let report else { return "" }
        return tab == .exact ? L("\(report.exactFiles) files") : L("\(report.similarPhotos) photos")
    }

    /// What a list holds, copies of files or photos, and the sentences that count them.
    private enum Words {
        case copies, photos

        func moving(_ n: Int) -> String {
            self == .copies ? L("Moving \(n) copies to the Trash.") : L("Moving \(n) photos to the Trash.")
        }

        var tickSome: String {
            self == .copies
                ? L("Nothing is selected. Tick the copies you want to remove.")
                : L("Nothing is selected. Tick the photos you want to remove.")
        }

        func selected(_ n: Int, _ size: String) -> String {
            self == .copies
                ? L("\(n) copies selected · \(size). They go to the Trash.")
                : L("\(n) photos selected · \(size). They go to the Trash.")
        }

        func moved(_ n: Int, _ size: String) -> String {
            self == .copies ? L("\(n) copies moved to the Trash · \(size).") : L("\(n) photos moved to the Trash · \(size).")
        }

        func stayed(_ n: Int, why: String?) -> String {
            guard let why else { return self == .copies ? L("\(n) copies stayed.") : L("\(n) photos stayed.") }
            return self == .copies ? L("\(n) copies stayed: \(why).") : L("\(n) photos stayed: \(why).")
        }
    }

    private var noun: Words { tab == .exact ? .copies : .photos }

    /// The line at the foot of the screen.
    public var footerNote: String {
        let (count, bytes) = selection
        if isCleaning { return noun.moving(moving) }
        if let lastResult { return lastResult }
        guard report != nil, !sets.isEmpty else { return "" }
        guard count > 0 else { return noun.tickSome }
        return noun.selected(count, CopySize.string(bytes, units: units))
    }

    public var trashTitle: String {
        let count = selection.copies
        return count == 0 ? L("Move to Trash") : L("Move \(ByteFormat.count(count)) to Trash")
    }

    public var canTrash: Bool { selection.copies > 0 && !isCleaning && !phase.isScanning }

    // MARK: - Moving to the Trash

    /// Moves the ticked copies of the list that is showing to the Trash, through the
    /// engine. The kept copy of every set stays. In the demo the disk is not touched.
    @discardableResult
    public func moveSelectedToTrash() async -> CleanSummary {
        await move(sets, plan, noun)
    }

    /// Moves these copies to the Trash, whatever is ticked, and says why the ones that stay
    /// do. A copy is named by its path. Sauber keeps one copy of every set: where all of
    /// them are named, nothing of that set moves.
    public func move(copies ids: Set<String>) async -> (summary: CleanSummary, refused: [String]) {
        var refused: [String] = []
        var summary = CleanSummary()
        for (list, words) in [(exactSets, Words.copies), (similarSets, Words.photos)] {
            var plan = DuplicatePlan(sets: list, keep: keepRule)
            var wanted: [DuplicateSet] = []
            for set in list {
                guard set.copies.contains(where: { ids.contains($0.id) }) else { continue }
                guard plan.setRemoving(only: ids, in: set) else {
                    refused.append("Every copy of \(set.copies[0].url.lastPathComponent) was named, and one has to stay")
                    continue
                }
                wanted.append(set)
            }
            if !wanted.isEmpty { summary.merge(await move(wanted, plan, words)) }
        }
        return (summary, refused)
    }

    private func move(_ sets: [DuplicateSet], _ plan: DuplicatePlan, _ noun: Words) async -> CleanSummary {
        let marked = sets.flatMap { plan.removals(in: $0) }
        guard !marked.isEmpty, !isCleaning, !phase.isScanning else { return .nothing }

        if context.isDemo {
            let bytes = plan.selection(in: sets).bytes
            let summary = CleanSummary(freedBytes: bytes, removedItems: marked.count)
            let ids = Set(marked.map(\.id))
            finish(sets, noun, gone: ids, moved: ids, marked: marked.count, summary: summary, skipped: [])
            return summary
        }

        isCleaning = true
        moving = marked.count
        // The disk is looked at again first: a set whose kept copy changed is left alone.
        let removal = await Task.detached { plan.removal(for: sets, checkingDisk: true) }.value
        var summary = await context.engine.run(removal.requests, logTitle: L("Duplicates"))
        summary.outcomes += removal.skipped.map {
            CleanOutcome(id: "kept", section: .duplicates, title: L("Duplicates"), skipped: $0)
        }
        // Only what really left its place comes off the list, and only what Sauber was asked
        // to move counts as moved: a copy may have vanished on its own since the scan.
        let gone = await Task.detached { Set(marked.filter { !FSScan.exists($0.url) }.map(\.id)) }.value
        isCleaning = false
        let moved = gone.intersection(removal.requests.flatMap(\.paths).map(\.path))
        finish(sets, noun, gone: gone, moved: moved, marked: marked.count, summary: summary, skipped: removal.skipped)
        return summary
    }

    /// `sets` are the ones the move was about, whichever list is showing by now.
    private func finish(
        _ sets: [DuplicateSet], _ noun: Words, gone: Set<String>, moved: Set<String>, marked: Int,
        summary: CleanSummary, skipped: [String]
    ) {
        // What the move gave back, counted the way the table counts it: copies that share
        // their storage are not counted twice.
        let freed = sets.reduce(Int64(0)) { $0 + $1.frees(removing: moved.intersection($1.copies.map(\.id))) }
        report?.remove(copies: gone, keep: keepRule)
        exactPlan.prune(to: exactSets)
        similarPlan.prune(to: similarSets)

        var text = moved.isEmpty ? L("Nothing was moved.") : noun.moved(moved.count, CopySize.string(freed, units: units))
        let left = marked - gone.count
        if left > 0 {
            let why = skipped.first ?? summary.outcomes.compactMap { $0.skipped ?? $0.failures.first }.first
            text += Localization.gap + noun.stayed(left, why: why)
        }
        lastResult = text
    }
}

/// Sizes in the Duplicates table. Below 100 MB they keep one decimal when it is not zero
/// ("6.1 MB", "12.2 MB", "6 MB"), so that "Each" times the spare copies visibly adds up to
/// "Frees". Larger sizes read as they do everywhere else in Sauber.
nonisolated enum CopySize {
    static func string(_ bytes: Int64, units: ByteUnits = .decimal) -> String {
        let step: Double = units == .decimal ? 1000 : 1024
        let megabytes = Double(max(bytes, 0)) / (step * step)
        guard megabytes >= 0.9995, megabytes < 99.95 else { return ByteFormat.string(bytes, units: units) }
        let tenths = (megabytes * 10).rounded() / 10
        let text = tenths == tenths.rounded() ? String(Int(tenths)) : ByteFormat.number(tenths, decimals: 1)
        return "\(text) MB"
    }
}
