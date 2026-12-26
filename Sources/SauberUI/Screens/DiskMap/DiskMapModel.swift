import AppKit
import Observation
import SauberCore
import SwiftUI

/// The model behind the Disk Map: the measured tree, the folder on show, and the block
/// that is selected. Nothing here removes anything; the map only shows.
@Observable
public final class DiskMapModel: SectionModel {
    /// What the map is a map of.
    public enum Scope: Sendable, Equatable {
        /// The home folder: what a scan of the section measures.
        case home
        /// A whole disk, from its top folder.
        case volume
    }

    /// One step of the path above the map.
    public struct Crumb: Identifiable, Sendable, Equatable {
        public enum Target: Sendable, Equatable {
            /// The top of the disk.
            case disk
            /// A folder in the tree, as the ids that lead to it.
            case folder([String])
        }

        public var id: String
        public var title: String
        public var target: Target
        /// The folder on show: the last crumb.
        public var isCurrent: Bool

        public var isDisk: Bool { target == .disk }
    }

    public let section = SectionID.diskMap
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    /// The last scan of the home folder.
    public private(set) var report: DiskMapReport?

    public private(set) var volumes: [DiskMapVolume]
    public private(set) var volume: DiskMapVolume
    public private(set) var scope: Scope = .home
    /// The tree on show: the home folder's, or a whole disk's.
    public private(set) var tree: DiskMapNode?
    /// The ids that lead from the top of `tree` to the folder on show.
    public private(set) var trail: [String] = []
    /// The ids that lead from the folder on show to the selected block. Empty for none.
    public private(set) var selection: [String] = []
    /// The folder on show is being read again to list what is further down.
    public private(set) var isListingDeeper = false
    /// How far the scan that is running has got.
    public private(set) var progress: DiskMapProgress?

    /// The scan that is running.
    private var work: Task<Void, Never>?
    /// The read that lists deeper levels of the folder on show.
    private var deepening: Task<Void, Never>?
    /// Goes up with every scan, so a scan that was overtaken cannot write its result.
    private var generation = 0

    public init(context: AppContext) {
        self.context = context
        // The other disks are looked up when the section is opened, not while the app starts.
        let startup = DiskMapVolume.startup(context.env)
        self.volumes = [startup]
        self.volume = startup
    }

    // MARK: - What the Overview and the sidebar need

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? { nil }

    // MARK: - What the screen shows

    /// The folder on show.
    public var current: DiskMapNode? { tree?.node(at: trail) }

    /// The selected block, if there is one.
    public var selected: DiskMapNode? {
        selection.isEmpty ? nil : current?.node(at: selection)
    }

    /// What the footer describes: the selected block, or the folder on show.
    public var focus: DiskMapNode? { selected ?? current }

    /// The items of the folder on show, largest first.
    public var items: [DiskMapNode] { current?.sortedChildren ?? [] }

    /// The section that deals with what can be cleared in the focus, if it is one section.
    public var focusSection: SectionID? {
        guard let node = focus, node.clearableBytes > 0 else { return nil }
        return node.section
    }

    /// What the folder on show is called.
    public var currentTitle: String {
        guard let current else { return scope == .home ? L("Home") : volume.name }
        if current.path == context.env.home.path { return L("Home") }
        if scope == .volume, trail.isEmpty { return volume.name }
        return current.title
    }

    /// The path above the map: the disk, then every folder down to the one on show.
    public var crumbs: [Crumb] {
        var out = [Crumb(id: "disk", title: volume.name, target: .disk, isCurrent: scope == .volume && trail.isEmpty)]
        guard var node = tree else {
            if scope == .home { out.append(Crumb(id: "home", title: L("Home"), target: .folder([]), isCurrent: true)) }
            return out
        }
        let home = context.env.home.path
        if scope == .home {
            out.append(Crumb(id: node.id, title: L("Home"), target: .folder([]), isCurrent: trail.isEmpty))
        }
        for (i, id) in trail.enumerated() {
            guard let next = node.children.first(where: { $0.id == id }) else { break }
            node = next
            let crumb = Crumb(
                id: next.id, title: next.path == home ? L("Home") : next.title, target: .folder(Array(trail.prefix(i + 1))),
                isCurrent: i == trail.count - 1)
            // On a map of the whole disk, the folders that lead to home are one step: Home.
            if next.path == home { out.removeSubrange(1...) }
            out.append(crumb)
        }
        return out
    }

    /// The big figure and the sentence beside it.
    public func summary(units: ByteUnits) -> (figure: String, text: String) {
        let tail = L("Each block is a folder, sized by what it holds.")
        guard let current else {
            if case .failed(let why) = phase { return ("0 KB", why) }
            let measured = progress?.measuredBytes ?? 0
            return (
                ByteFormat.string(measured, units: units),
                scope == .home ? L("measured so far in your home folder.") : L("measured so far on \(volume.name)."))
        }
        let figure = ByteFormat.string(current.bytes, units: units)
        switch scope {
        case .home:
            guard let report else { return (figure, tail) }
            if trail.isEmpty {
                let share = Self.percent(current.bytes, of: report.volume.usedBytes)
                return (figure, L("in your home folder, \(share) of what is on \(report.volume.name).") + Localization.gap + tail)
            }
            let share = Self.percent(current.bytes, of: report.root.bytes)
            return (figure, L("in \(context.env.display(current.url)), \(share) of your home folder.") + Localization.gap + tail)
        case .volume:
            if trail.isEmpty { return (figure, L("on \(volume.name).") + Localization.gap + tail) }
            let share = Self.percent(current.bytes, of: tree?.bytes ?? 0)
            let place = current.path == context.env.home.path
                ? L("in your home folder, \(share) of what is on \(volume.name).")
                : L("in \(context.env.display(current.url)), \(share) of what is on \(volume.name).")
            return (figure, place + Localization.gap + tail)
        }
    }

    /// The path in the footer, as Sauber shows paths.
    public var focusPath: String {
        guard let node = focus, !node.path.isEmpty else { return "" }
        return context.env.display(node.url)
    }

    /// The sentence in the footer: how big the focus is, what is in it, and how much of it
    /// can be cleared.
    public func focusNote(units: ByteUnits) -> String {
        guard let node = focus else {
            if case .failed(let why) = phase { return why }
            return phase.isScanning ? L("Measuring. This only reads; it changes nothing.") : ""
        }
        return Self.note(for: node, units: units)
    }

    /// "66.4 GB in 3 folders. 42.7 GB of it is safe to clear."
    public nonisolated static func note(for node: DiskMapNode, units: ByteUnits) -> String {
        func size(_ bytes: Int64) -> String { ByteFormat.string(bytes, units: units) }
        let whole = size(node.bytes)
        // What is inside is part of the sentence, so each way of saying it is one text.
        let first = if node.kind == .smaller, node.itemCount > 0 {
            L("\(whole) in \(node.itemCount) items.")
        } else if node.folders > 0, node.files > 0 {
            L("\(whole) in \(node.folders) folders and \(L("\(node.files) files")).")
        } else if node.folders > 0 {
            L("\(whole) in \(node.folders) folders.")
        } else if node.files > 0 {
            L("\(whole) in \(node.files) files.")
        } else {
            whole + "."
        }
        var sentences = [first]

        if node.unreadable {
            sentences.append(L("Sauber could not open it, so this is only what could be measured."))
            return sentences.joined(separator: Localization.gap)
        }
        let safe = node.safeBytes, review = node.reviewBytes
        if node.bytes <= 0 {
            // Nothing to say about the parts of nothing.
        } else if safe == node.bytes {
            sentences.append(L("All of it is safe to clear."))
        } else if review == node.bytes {
            sentences.append(L("All of it is worth a look."))
        } else if safe > 0, review > 0 {
            sentences.append(L("\(size(safe)) of it is safe to clear, \(size(review)) is worth a look."))
        } else if safe > 0 {
            sentences.append(L("\(size(safe)) of it is safe to clear."))
        } else if review > 0 {
            sentences.append(L("\(size(review)) of it is worth a look."))
        } else {
            sentences.append(L("Sauber leaves all of it alone."))
        }
        // A folder that is all in one state can say why.
        if let reason = node.reason, !reason.isEmpty, node.bytes > 0, !node.isMixed {
            sentences.append(reason)
        }
        if node.unreadableInside > 0 {
            sentences.append(L("\(node.unreadableInside) folders in it could not be read, so it may be larger."))
        }
        return sentences.joined(separator: Localization.gap)
    }

    /// "88%", or "less than 1%" for a sliver.
    nonisolated static func percent(_ part: Int64, of whole: Int64) -> String {
        guard whole > 0 else { return L("\(0)%") }
        let share = min(Double(part) / Double(whole), 1) * 100
        if share > 0, share < 0.5 { return L("less than 1%") }
        return L("\(Int(share.rounded()))%")
    }

    // MARK: - Scanning

    /// Scans the home folder the first time the section is opened.
    public func scanIfNeeded() async {
        guard phase == .idle else { return }
        await scan()
    }

    /// Measures the home folder. Changes nothing on disk.
    public func scan() async {
        if context.isDemo {
            loadDemo()
            return
        }
        work?.cancel()
        stopListingDeeper()
        generation += 1
        let mine = generation
        // A rescan keeps the old map on show until the new one is ready.
        let remembered = scope == .home ? trail : []
        if scope != .home {
            scope = .home
            tree = nil
            trail = []
            selection = []
        }
        if let startup = volumes.first(where: { $0.isStartup }) { volume = startup }
        let env = context.env
        phase = .scanning(env.display(env.home))
        progress = nil
        let scanner = DiskMapScanner(context: context)
        let task = Task { [weak self] in
            let report = await scanner.scan(detail: { p in
                Task { @MainActor in self?.note(p, generation: mine) }
            })
            guard let self, !Task.isCancelled, mine == self.generation else { return }
            self.progress = nil
            if report.root.unreadable, report.root.children.isEmpty {
                self.tree = nil
                self.phase = .failed(L("Sauber could not read your home folder."))
                return
            }
            self.report = report
            self.tree = report.root
            self.trail = Self.reachable(remembered, in: report.root)
            self.selection = []
            self.phase = .ready
            self.listDeeperIfNeeded()
        }
        work = task
        await task.value
    }

    /// Measures again what is on show: the home folder, or the whole disk.
    public func rescan() async {
        switch scope {
        case .home: await scan()
        case .volume: await mapVolume()
        }
    }

    public func loadDemo() {
        work?.cancel()
        stopListingDeeper()
        generation += 1
        let demo = DiskMapReport.demo(developer: context.env.isDeveloperDemo)
        report = demo
        tree = demo.root
        scope = .home
        trail = []
        selection = DiskMapReport.demoSelection(developer: context.env.isDeveloperDemo)
        progress = nil
        phase = .ready
    }

    /// Measures a whole disk from its top folder and shows that instead of the home folder.
    private func mapVolume() async {
        // The demo has the home folder only, and never reads the disk.
        guard !context.isDemo else { return }
        work?.cancel()
        stopListingDeeper()
        generation += 1
        let mine = generation
        scope = .volume
        tree = nil
        trail = []
        selection = []
        progress = nil
        phase = .scanning(volume.name)
        let root = URL(fileURLWithPath: volume.root)
        let name = volume.name
        let scanner = DiskMapScanner(context: context)
        let task = Task { [weak self] in
            let node = await scanner.tree(of: root, progress: { p in
                Task { @MainActor in self?.note(p, generation: mine) }
            })
            guard let self, !Task.isCancelled, mine == self.generation else { return }
            self.progress = nil
            if node.unreadable, node.children.isEmpty {
                self.phase = .failed(L("Sauber could not read \(name)."))
                return
            }
            self.tree = node
            self.phase = .ready
            self.listDeeperIfNeeded()
        }
        work = task
        await task.value
    }

    private func note(_ p: DiskMapProgress, generation: Int) {
        guard generation == self.generation, phase.isScanning else { return }
        progress = p
        phase = .scanning(p.path)
    }

    /// The part of a trail that still leads somewhere in a new tree.
    private nonisolated static func reachable(_ trail: [String], in tree: DiskMapNode) -> [String] {
        var out: [String] = []
        var node = tree
        for id in trail {
            guard let next = node.children.first(where: { $0.id == id }), next.canZoom else { break }
            out.append(id)
            node = next
        }
        return out
    }

    // MARK: - Finding one's way

    /// Selects the block at the end of `path`, counted from the folder on show.
    public func select(_ path: [String]) {
        guard path.isEmpty || current?.node(at: path) != nil else { return }
        selection = path
    }

    /// A click on a block of the map. The first click on a folder's blocks selects the
    /// folder; a click inside a folder that is already selected selects the block itself.
    public func click(_ path: [String]) {
        guard !path.isEmpty else {
            selection = []
            return
        }
        var shared = 0
        while shared < min(selection.count, path.count), selection[shared] == path[shared] { shared += 1 }
        select(selection.count >= 2 && shared >= 2 ? path : Array(path.prefix(2)))
    }

    /// Goes into the folder a double-click on a block means: the block's folder if it can be
    /// opened, else the folder around it.
    public func zoom(into path: [String]) {
        guard let current else { return }
        for length in stride(from: min(path.count, 2), through: 1, by: -1) {
            let candidate = Array(path.prefix(length))
            if current.node(at: candidate)?.canZoom == true {
                show(trail + candidate, selecting: [])
                return
            }
        }
    }

    /// Goes to a folder by its path, or to the closest one around it that the map has.
    public func show(path: String) {
        guard let tree else { return }
        let wanted = context.env.expand(path).standardizedFileURL.path
        var node = tree, trail: [String] = [], left: [String] = []
        while let next = node.children.first(where: { !$0.path.isEmpty && (wanted == $0.path || wanted.hasPrefix($0.path + "/")) }) {
            guard next.canZoom else {
                left = [next.id]
                break
            }
            trail.append(next.id)
            node = next
        }
        show(trail, selecting: left)
    }

    /// Follows a crumb of the path above the map.
    public func go(to crumb: Crumb) {
        switch crumb.target {
        case .folder(let target):
            guard target != trail else { return }
            // Coming back up, the folder just left stays selected.
            let left = trail.count > target.count && Array(trail.prefix(target.count)) == target
                ? Array(trail.dropFirst(target.count).prefix(2)) : []
            show(target, selecting: left)
        case .disk:
            if scope == .volume {
                guard !trail.isEmpty else { return }
                show([], selecting: Array(trail.prefix(2)))
            } else {
                Task { await mapVolume() }
            }
        }
    }

    /// Shows another disk. The startup disk opens on the home folder.
    public func choose(volume id: String) {
        guard let chosen = volumes.first(where: { $0.id == id }) else { return }
        guard chosen != volume || scope != .home else { return }
        volume = chosen
        if chosen.isStartup {
            showHome()
        } else {
            Task { await mapVolume() }
        }
    }

    /// Looks again at which disks are there.
    public func refreshVolumes() async {
        let found = await DiskMapVolume.listMounted(context.env)
        guard found != volumes else { return }
        volumes = found
        if !found.contains(volume), let startup = found.first(where: { $0.isStartup }) {
            volume = startup
            showHome()
        }
    }

    private func showHome() {
        work?.cancel()
        stopListingDeeper()
        generation += 1
        scope = .home
        trail = []
        selection = []
        progress = nil
        if let report {
            tree = report.root
            phase = .ready
        } else {
            tree = nil
            phase = .idle
            Task { await scan() }
        }
    }

    private func show(_ target: [String], selecting: [String]) {
        guard let tree, tree.node(at: target) != nil else { return }
        trail = target
        selection = []
        select(selecting)
        listDeeperIfNeeded()
    }

    /// Shows the focus in Finder.
    public func reveal() {
        guard !context.isDemo, let node = focus, !node.path.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    // MARK: - Listing what is further down

    private func stopListingDeeper() {
        deepening?.cancel()
        deepening = nil
        isListingDeeper = false
    }

    /// The map draws three levels. A scan lists four, so one step into the tree is there at
    /// once; from then on the folder on show is read again to list what is below it.
    private func listDeeperIfNeeded() {
        stopListingDeeper()
        guard !context.isDemo, phase == .ready, let node = current, node.needsListing(levels: 3) else { return }
        let target = trail
        let mine = generation
        let scanner = DiskMapScanner(context: context)
        let url = node.url
        isListingDeeper = true
        deepening = Task { [weak self] in
            let fresh = await scanner.tree(of: url)
            guard let self, !Task.isCancelled, mine == self.generation, self.trail == target, let tree = self.tree
            else { return }
            self.isListingDeeper = false
            self.deepening = nil
            // A folder that has gone or cannot be read any more is left as it was.
            guard !fresh.unreadable else { return }
            var listed = fresh
            if let old = tree.node(at: target) {
                listed.id = old.id
                listed.name = old.name
            }
            self.tree = tree.replacing(at: target, with: listed)
            if self.selected == nil { self.selection = [] }
        }
    }
}
