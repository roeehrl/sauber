import Foundation

/// The areas of the Developer section, in the order the screen lists them.
public enum DeveloperGroupID: String, Codable, Sendable, CaseIterable, Identifiable {
    case packageCaches
    case containers
    case virtualMachines
    case xcode
    case emulators
    case buildFolders
    case worktrees
    case aiTools

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .packageCaches: L("Package caches")
        case .containers: L("Containers")
        case .virtualMachines: L("Virtual machines")
        case .emulators: L("Android emulators")
        case .xcode: "Xcode"
        case .buildFolders: L("Build folders")
        case .worktrees: L("Git worktrees")
        case .aiTools: L("AI tools")
        }
    }
}

/// How much of a row is selected.
public enum DeveloperSelection: String, Codable, Sendable {
    /// None of it.
    case nothing
    /// Only the stale part: old simulators, build folders of projects nobody touched.
    case stale
    /// All of it.
    case all
}

/// One thing a clean removes: a folder, a simulator, the result of one command.
public struct DeveloperPart: Sendable, Codable, Hashable, Identifiable {
    public var id: String
    /// What the log and the progress line call it: "node_modules in ~/git/app".
    public var title: String
    /// What is removed, or for a command, what is measured before and after.
    public var paths: [URL]
    public var method: CleanMethod
    /// What removing it frees.
    public var bytes: Int64
    /// How many things go with it. Files, or images and containers for Docker.
    public var items: Int
    /// It belongs to what "Stale only" selects.
    public var stale: Bool
    /// When the project or device it belongs to was last used, if that is known.
    public var modified: Date?
    /// Apps that must be closed first, by bundle ID.
    public var requiresClosedApps: [String]
    /// The name of the disk it is on when that is not the startup disk: a virtual machine a
    /// tool keeps on an external drive. Removing it frees space there, not on the Mac, so it
    /// is left out of the section's totals. Nil for everything on the startup disk.
    public var volume: String?
    /// It is a virtual machine or a disk of one, which `PathSafety` protects from every
    /// other rule. Only the rows that list machines by name set this.
    public var removesMachineFiles: Bool

    public init(
        id: String, title: String, paths: [URL], method: CleanMethod, bytes: Int64, items: Int = 1,
        stale: Bool = true, modified: Date? = nil, requiresClosedApps: [String] = [], volume: String? = nil,
        removesMachineFiles: Bool = false
    ) {
        self.id = id
        self.title = title
        self.paths = paths
        self.method = method
        self.bytes = bytes
        self.items = items
        self.stale = stale
        self.modified = modified
        self.requiresClosedApps = requiresClosedApps
        self.volume = volume
        self.removesMachineFiles = removesMachineFiles
    }

    /// What removing it frees on the startup disk: nothing, when it is on another one.
    public var startupBytes: Int64 { volume == nil ? bytes : 0 }

    public func request() -> CleanRequest {
        CleanRequest(
            id: id, section: .developer, title: title, paths: paths, method: method,
            requiresClosedApps: requiresClosedApps, removesMachineFiles: removesMachineFiles)
    }
}

/// A row of the Developer screen: a cache, a kind of build folder, the simulators.
public struct DeveloperRow: Sendable, Codable, Hashable, Identifiable {
    /// How the screen draws the row.
    public enum Layout: String, Codable, Sendable {
        /// Name and evidence on one line.
        case oneLine
        /// Name over a sentence.
        case twoLine
        /// Name over a count, with a bar that shows the stale part of the whole.
        case bar
    }

    /// How much of the row a selection covers.
    public enum Coverage: Sendable, Equatable { case nothing, part, whole }

    public var id: String
    public var title: String
    /// The line beside or under the name: the evidence, or a sentence about what was found.
    public var detail: String
    /// The folder, or the exact command Sauber runs.
    public var evidence: String
    public var layout: Layout
    public var parts: [DeveloperPart]
    /// The data rebuilds itself, so the row is selected without the user asking.
    public var safe: Bool
    /// It holds something that cannot be recreated. Never selected for the user.
    public var holdsData: Bool
    /// The part that is not stale rebuilds itself too, so "Everything" may select it.
    public var freshIsSafe: Bool
    /// The row shows "of N GB" under its figure.
    public var showsTotal: Bool
    /// Why it cannot be cleaned right now ("Xcode is open"), if it cannot.
    public var blocked: String?
    public var why: String
    public var whatHappens: String

    public init(
        id: String, title: String, detail: String, evidence: String? = nil, layout: Layout = .oneLine,
        parts: [DeveloperPart], safe: Bool = true, holdsData: Bool = false, freshIsSafe: Bool = false,
        showsTotal: Bool = false, blocked: String? = nil, why: String = "", whatHappens: String = ""
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.evidence = evidence ?? detail
        self.layout = layout
        self.parts = parts
        self.safe = safe && !holdsData
        self.holdsData = holdsData
        self.freshIsSafe = freshIsSafe
        self.showsTotal = showsTotal
        self.blocked = blocked
        self.why = why
        self.whatHappens = whatHappens
    }

    public var totalBytes: Int64 { parts.reduce(0) { $0 + $1.bytes } }
    public var staleBytes: Int64 { parts.reduce(0) { $0 + ($1.stale ? $1.bytes : 0) } }
    public var totalItems: Int { parts.reduce(0) { $0 + $1.items } }
    /// The part of the row that is on the startup disk.
    public var startupBytes: Int64 { parts.reduce(0) { $0 + $1.startupBytes } }
    /// Only a part of the row is stale.
    public var isPartial: Bool { staleBytes < totalBytes }

    public func parts(_ selection: DeveloperSelection) -> [DeveloperPart] {
        switch selection {
        case .nothing: []
        case .stale: parts.filter(\.stale)
        case .all: parts
        }
    }

    public func bytes(_ selection: DeveloperSelection) -> Int64 {
        parts(selection).reduce(0) { $0 + $1.bytes }
    }

    /// What a selection frees on the startup disk.
    public func startupBytes(_ selection: DeveloperSelection) -> Int64 {
        parts(selection).reduce(0) { $0 + $1.startupBytes }
    }

    public func items(_ selection: DeveloperSelection) -> Int {
        parts(selection).reduce(0) { $0 + $1.items }
    }

    public func coverage(_ selection: DeveloperSelection) -> Coverage {
        let selected = parts(selection)
        if selected.isEmpty { return .nothing }
        return selected.count == parts.count ? .whole : .part
    }

    /// What Sauber selects on its own. Rows that hold data, rows that are only worth a look
    /// and rows that cannot be cleaned right now are never selected.
    public func defaultSelection(scope: SauberSettings.DeveloperScope) -> DeveloperSelection {
        guard safe, !holdsData, blocked == nil else { return .nothing }
        let wanted: DeveloperSelection = scope == .everything && freshIsSafe ? .all : .stale
        return normalized(wanted)
    }

    /// The selection a click on the checkbox leads to: nothing, then the stale part, then
    /// all of it, then nothing again. Rows without a stale part switch between nothing and all.
    public func nextSelection(after current: DeveloperSelection) -> DeveloperSelection {
        guard blocked == nil else { return .nothing }
        switch normalized(current) {
        case .nothing: return staleBytes > 0 ? normalized(.stale) : .all
        case .stale: return .all
        case .all: return .nothing
        }
    }

    /// The same selection in its simplest form: "stale" of a row that is stale all through
    /// is "all", and of a row with nothing stale is "nothing".
    public func normalized(_ selection: DeveloperSelection) -> DeveloperSelection {
        switch coverage(selection) {
        case .nothing: .nothing
        case .whole: .all
        case .part: .stale
        }
    }
}

/// One panel of the Developer screen.
public struct DeveloperGroup: Sendable, Codable, Hashable, Identifiable {
    public var id: DeveloperGroupID
    public var rows: [DeveloperRow]
    /// Something the user should know about the whole area: "Docker is not running".
    public var note: String?

    public init(id: DeveloperGroupID, rows: [DeveloperRow], note: String? = nil) {
        self.id = id
        self.rows = rows
        self.note = note
    }

    public var title: String { id.title }
    public var totalBytes: Int64 { rows.reduce(0) { $0 + $1.totalBytes } }
    public var isEmpty: Bool { rows.isEmpty && note == nil }
}

/// What a scan of this section found.
public struct DeveloperReport: CleanableReport {
    public static let section = SectionID.developer
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?
    /// The areas that have something to show, in screen order.
    public var groups: [DeveloperGroup]
    /// The scope the totals were worked out for.
    public var scope: SauberSettings.DeveloperScope
    public var staleBuildFolderDays: Int
    public var staleSimulatorDays: Int
    /// Things the scan could not look at, in plain words.
    public var notes: [String]
    /// Parts something was using during the scan, by ID: a Gradle cache with a daemon
    /// running. `DeveloperCleaner` stops the daemon first; a plain list of requests cannot,
    /// so `defaultCleanRequests()` leaves these out.
    public var partsInUse: Set<String> = []

    public static let foundHeadline = L("Simulators, package caches, stale build folders")
    public static let emptyHeadline = L("No developer caches or build folders found")

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
        self.groups = []
        self.scope = .staleOnly
        self.staleBuildFolderDays = 30
        self.staleSimulatorDays = 60
        self.notes = []
    }

    /// A report from what was found. The totals are worked out from the rows.
    public init(
        groups: [DeveloperGroup], scope: SauberSettings.DeveloperScope, staleBuildFolderDays: Int = 30,
        staleSimulatorDays: Int = 60, notes: [String] = []
    ) {
        self.totals = .zero
        self.headline = ""
        self.attention = nil
        self.groups = groups.filter { !$0.isEmpty }
        self.scope = scope
        self.staleBuildFolderDays = staleBuildFolderDays
        self.staleSimulatorDays = staleSimulatorDays
        self.notes = notes
        retotal()
    }

    public var rows: [DeveloperRow] { groups.flatMap(\.rows) }

    public func group(_ id: DeveloperGroupID) -> DeveloperGroup? {
        groups.first { $0.id == id }
    }

    public func row(_ id: String) -> DeveloperRow? {
        rows.first { $0.id == id }
    }

    /// How many areas have something that can be cleared.
    public var areasWithFindings: Int { groups.filter { !$0.rows.isEmpty }.count }

    /// What Sauber selects on its own for a scope, by row.
    public func defaultSelection(scope: SauberSettings.DeveloperScope? = nil) -> [String: DeveloperSelection] {
        let scope = scope ?? self.scope
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.defaultSelection(scope: scope)) })
    }

    public func selectedBytes(_ selection: [String: DeveloperSelection]) -> Int64 {
        rows.reduce(0) { $0 + $1.bytes(selection[$1.id] ?? .nothing) }
    }

    /// What a selection frees on the startup disk. `selectedBytes` also counts what is on
    /// other disks.
    public func selectedStartupBytes(_ selection: [String: DeveloperSelection]) -> Int64 {
        rows.reduce(0) { $0 + $1.startupBytes(selection[$1.id] ?? .nothing) }
    }

    /// What was found on disks other than the startup disk. The totals leave it out.
    public var otherDiskBytes: Int64 { rows.reduce(0) { $0 + $1.totalBytes - $1.startupBytes } }

    public func selectedItems(_ selection: [String: DeveloperSelection]) -> Int {
        rows.reduce(0) { $0 + $1.items(selection[$1.id] ?? .nothing) }
    }

    /// The parts a selection covers, in screen order.
    public func selectedParts(_ selection: [String: DeveloperSelection]) -> [DeveloperPart] {
        rows.flatMap { $0.parts(selection[$0.id] ?? .nothing) }
    }

    public func cleanRequests(for selection: [String: DeveloperSelection]) -> [CleanRequest] {
        selectedParts(selection).map { $0.request() }
    }

    public func defaultCleanRequests() -> [CleanRequest] {
        cleanRequests(for: defaultSelection()).filter { !partsInUse.contains($0.id) }
    }

    /// Works the totals and the headline out again after the rows or the scope changed.
    /// Found is everything, safe is what Sauber selects on its own, review is the rest.
    /// These are figures for the startup disk: a machine on an external drive shows its size
    /// in its row, but removing it wins no space on the Mac.
    public mutating func retotal() {
        let selection = defaultSelection()
        let found = rows.reduce(0) { $0 + $1.startupBytes }
        let safe = selectedStartupBytes(selection)
        totals = SectionTotals(
            foundBytes: found, safeBytes: safe, reviewBytes: max(found - safe, 0), items: selectedItems(selection))
        headline = found > 0 || !rows.isEmpty ? Self.foundHeadline : Self.emptyHeadline
    }

    /// The report without the parts that were removed. Rows and areas left with nothing go.
    public func removing(partIDs: Set<String>) -> DeveloperReport {
        var partIDs = partIDs
        // `docker image prune -a` takes the untagged images along, selected or not.
        if partIDs.contains("containers.taggedImages") { partIDs.insert("containers.images") }
        var copy = self
        copy.groups = groups.compactMap { group in
            var g = group
            g.rows = group.rows.compactMap { row in
                var r = row
                r.parts.removeAll { partIDs.contains($0.id) }
                return r.parts.isEmpty ? nil : r
            }
            return g.isEmpty ? nil : g
        }
        copy.retotal()
        return copy
    }
}
