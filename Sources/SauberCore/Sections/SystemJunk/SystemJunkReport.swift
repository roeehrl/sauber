import Foundation

/// The five kinds of junk this section clears, in the order the screen lists them.
public enum SystemJunkKindID: String, Codable, Sendable, CaseIterable, Identifiable {
    case logs
    case appCaches
    case updaterLeftovers
    case browserCaches
    case thumbnailCaches

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .logs: L("Logs")
        case .appCaches: L("App caches")
        case .updaterLeftovers: L("Updater leftovers")
        case .browserCaches: L("Browser caches")
        case .thumbnailCaches: L("Thumbnail caches")
        }
    }

    /// How many things the kind holds, as the head of its list says it: "1,902 files".
    public func counted(_ count: Int) -> String {
        switch self {
        case .logs: L("\(count) files")
        case .appCaches, .thumbnailCaches: L("\(count) caches")
        case .updaterLeftovers: L("\(count) items")
        case .browserCaches: L("\(count) browsers")
        }
    }

    /// What the screen says while the kind is being measured: "Measuring logs".
    public var measuring: String {
        switch self {
        case .logs: L("Measuring logs")
        case .appCaches: L("Measuring app caches")
        case .updaterLeftovers: L("Measuring updater leftovers")
        case .browserCaches: L("Measuring browser caches")
        case .thumbnailCaches: L("Measuring thumbnail caches")
        }
    }

    /// The English word for what the kind counts. It cannot be translated on its own, because
    /// the form depends on the number: text for the screen comes from `counted`.
    public func noun(_ count: Int) -> String {
        let one = count == 1
        return switch self {
        case .logs: one ? "file" : "files"
        case .appCaches, .thumbnailCaches: one ? "cache" : "caches"
        case .updaterLeftovers: one ? "item" : "items"
        case .browserCaches: one ? "browser" : "browsers"
        }
    }
}

/// One row of a kind: a folder of logs, an app's cache, a browser's cache. A row is removed
/// in one or more parts, each of which is a `CleanItem` the rules produced.
public struct SystemJunkItem: Sendable, Codable, Identifiable, Hashable {
    /// How a row is removed.
    public enum Source: String, Codable, Sendable {
        /// Files and folders, removed by the clean engine.
        case files
        /// A tool that owns the data, run by the clean engine.
        case command
        /// System folders only the root helper can reach.
        case helper
    }

    public var id: String
    public var kind: SystemJunkKindID
    public var title: String
    /// What the row shows as proof: the folder, or the command Sauber runs.
    public var evidence: String
    /// What kind of thing it is, for the inspector: "Folder of log files".
    public var what: String
    /// The folders or files the row stands for, for Reveal in Finder and for exclusions.
    /// For a folded row, the folder the small things are in.
    public var places: [URL]
    /// The pieces the clean engine removes. Empty for a helper row.
    public var parts: [CleanItem]
    /// How many things on disk the row stands for: 1, or the number folded into a
    /// "smaller logs" row.
    public var entries: Int
    /// Many small things folded into one row.
    public var isFolded: Bool
    public var source: Source
    /// What removing it frees.
    public var bytes: Int64
    public var files: Int
    public var modified: Date?
    public var oldest: Date?
    public var why: String
    public var whatHappens: String
    /// Selected without the user asking. Everything in this section rebuilds itself, so
    /// every row that can be cleaned is.
    public var selected: Bool
    /// Why it cannot be cleaned right now ("Safari is open"), if it cannot.
    public var blocked: String?

    public init(
        id: String, kind: SystemJunkKindID, title: String, evidence: String, what: String,
        places: [URL] = [], parts: [CleanItem] = [], entries: Int = 1, isFolded: Bool = false,
        source: Source = .files, bytes: Int64, files: Int = 0, modified: Date? = nil, oldest: Date? = nil,
        why: String, whatHappens: String, selected: Bool = true, blocked: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.evidence = evidence
        self.what = what
        self.places = places
        self.parts = parts
        self.entries = entries
        self.isFolded = isFolded
        self.source = source
        self.bytes = bytes
        self.files = files
        self.modified = modified
        self.oldest = oldest
        self.why = why
        self.whatHappens = whatHappens
        self.selected = selected && blocked == nil
        self.blocked = blocked
    }

    /// A row made of the parts the rules produced. Its size, file count and dates are the
    /// parts' added up. Without `places`, the row stands for exactly what its parts remove.
    public init(
        id: String, kind: SystemJunkKindID, title: String, evidence: String, what: String,
        places: [URL]? = nil, parts: [CleanItem], entries: Int = 1, isFolded: Bool = false,
        blocked: String? = nil
    ) {
        var modified: Date?
        var oldest: Date?
        for p in parts {
            if let m = p.modified { modified = max(modified ?? m, m) }
            if let o = p.oldest { oldest = min(oldest ?? o, o) }
        }
        let blocked = blocked ?? parts.lazy.compactMap(\.blocked).first
        self.init(
            id: id, kind: kind, title: title, evidence: evidence, what: what,
            places: places ?? parts.flatMap(\.paths), parts: parts, entries: entries, isFolded: isFolded,
            source: parts.contains { $0.method.isCommand } ? .command : .files,
            bytes: parts.reduce(0) { $0 + $1.bytes }, files: parts.reduce(0) { $0 + $1.files },
            modified: modified, oldest: oldest, why: parts.first?.why ?? "",
            whatHappens: parts.first?.whatHappens ?? "",
            selected: parts.allSatisfy(\.selected), blocked: blocked)
    }

    /// What `blocked` says of a folder with a checkout of a repository in it. Someone may have
    /// put it in a cache folder, but it can hold work that exists nowhere else.
    public static let holdsRepository = L("Holds a source code repository")

    /// What `blocked` says of a folder with a browser profile in it: cookies and sign-ins that
    /// nothing brings back.
    public static let holdsProfile = L("Holds a browser profile with sign-ins")

    /// It is not held back for now but for good: it holds something that does not rebuild itself.
    public var isNotJunk: Bool { blocked == Self.holdsRepository || blocked == Self.holdsProfile }

    /// What happens to the row, given where Settings sends caches. The clean engine follows
    /// the setting as it is at the time of the clean, so the words do too.
    public func whatHappens(cachesGoTo removal: SauberSettings.CacheRemoval) -> String {
        removal == .trash && source == .files ? SystemJunkRules.trashWhatHappens : whatHappens
    }

    /// It can be cleaned now: nothing it belongs to is open.
    public var isCleanable: Bool { blocked == nil }

    /// Everything the clean engine is asked to remove for this row.
    public var paths: [URL] { parts.flatMap(\.paths) }

    /// The row can be left out of future scans by excluding its places. A folded row
    /// stands for too many things, and the helper keeps its own list.
    public var canBeExcluded: Bool { !isFolded && source != .helper && !places.isEmpty }

    /// Apps that must be closed before the row is cleaned, by bundle ID.
    public var requiresClosedApps: [String] {
        var seen = Set<String>()
        return parts.flatMap(\.requiresClosedApps).filter { seen.insert($0).inserted }
    }

    /// What the clean engine is asked to do for this row. Nothing for a helper row: the
    /// helper has its own task.
    public func requests() -> [CleanRequest] {
        guard source != .helper else { return [] }
        return parts.enumerated().map { index, part in
            CleanRequest(
                id: parts.count == 1 ? id : "\(id)#\(index + 1)", section: .systemJunk, title: title,
                paths: part.paths, method: part.method, requiresClosedApps: part.requiresClosedApps)
        }
    }
}

/// One of the five kinds with the rows found for it.
public struct SystemJunkKind: Sendable, Codable, Identifiable, Hashable {
    public var id: SystemJunkKindID
    public var items: [SystemJunkItem]

    public init(id: SystemJunkKindID, items: [SystemJunkItem] = []) {
        self.id = id
        self.items = items
    }

    public var title: String { id.title }

    /// The rows that can be cleaned now.
    public var cleanable: [SystemJunkItem] { items.filter(\.isCleanable) }
    /// What cleaning the kind frees. Rows that are skipped for now do not count.
    public var bytes: Int64 { cleanable.reduce(0) { $0 + $1.bytes } }
    /// How many things the kind holds, counting each thing folded into a "smaller" row.
    public var entries: Int { cleanable.reduce(0) { $0 + $1.entries } }
    /// What is held back because an app is open.
    public var blockedBytes: Int64 { items.filter { !$0.isCleanable }.reduce(0) { $0 + $1.bytes } }
}

/// Something this section sees and leaves alone, with the reason.
public struct SystemJunkNote: Sendable, Codable, Identifiable, Hashable {
    public var id: String
    public var title: String
    public var detail: String

    public init(id: String, title: String, detail: String) {
        self.id = id
        self.title = title
        self.detail = detail
    }
}

/// A place this section wanted to look at and macOS would not open. It is left out of the
/// figures and named, so the user knows they are not the whole picture.
public struct SystemJunkUnreadable: Sendable, Codable, Hashable {
    public var kind: SystemJunkKindID
    /// The place as the user knows it: "Safari cache".
    public var name: String

    public init(kind: SystemJunkKindID, name: String) {
        self.kind = kind
        self.name = name
    }
}

/// What a scan of this section found.
public struct SystemJunkReport: CleanableReport {
    public static let section = SectionID.systemJunk
    public static let defaultHeadline = L("Logs, app caches, browser caches, updater leftovers")

    /// All five kinds, in order. A kind with nothing found has no rows.
    public var kinds: [SystemJunkKind] {
        didSet { totals = Self.totals(of: kinds) }
    }
    /// What Sauber leaves alone here, and why: language files, document versions, the Trash.
    public var leftAlone: [SystemJunkNote]
    /// The size of the Trash, or nil when it could not be read. Shown, never emptied.
    public var trashBytes: Int64?
    /// Places that could not be read and were therefore left out.
    public var unreadable: [SystemJunkUnreadable]
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        self.kinds = SystemJunkKindID.allCases.map { SystemJunkKind(id: $0) }
        self.leftAlone = []
        self.trashBytes = nil
        self.unreadable = []
        self.totals = totals
        self.headline = headline
        self.attention = attention
    }

    /// A report of the rows found. Kinds are put in the screen's order and the totals are
    /// worked out from the rows.
    public init(
        kinds: [SystemJunkKind], leftAlone: [SystemJunkNote] = [], trashBytes: Int64? = nil,
        unreadable: [SystemJunkUnreadable] = [], headline: String = SystemJunkReport.defaultHeadline
    ) {
        let ordered = SystemJunkKindID.allCases.map { id in
            SystemJunkKind(id: id, items: kinds.filter { $0.id == id }.flatMap(\.items))
        }
        self.kinds = ordered
        self.leftAlone = leftAlone
        self.trashBytes = trashBytes
        self.unreadable = unreadable
        self.totals = Self.totals(of: ordered)
        self.headline = headline
        self.attention = nil
    }

    /// Found and safe are the same here: everything that can be cleaned rebuilds itself and
    /// is selected. Rows held back by an open app are counted in neither.
    public static func totals(of kinds: [SystemJunkKind]) -> SectionTotals {
        let found = kinds.reduce(Int64(0)) { $0 + $1.bytes }
        let safe = kinds.flatMap(\.cleanable).filter(\.selected).reduce(Int64(0)) { $0 + $1.bytes }
        return SectionTotals(
            foundBytes: found, safeBytes: safe, reviewBytes: max(found - safe, 0),
            items: kinds.reduce(0) { $0 + $1.entries })
    }

    public subscript(kind: SystemJunkKindID) -> SystemJunkKind {
        get { kinds.first { $0.id == kind } ?? SystemJunkKind(id: kind) }
        set {
            if let i = kinds.firstIndex(where: { $0.id == kind }) {
                kinds[i] = newValue
            } else {
                kinds.append(newValue)
            }
        }
    }

    /// Every row of every kind.
    public var items: [SystemJunkItem] { kinds.flatMap(\.items) }

    /// How many kinds have something to clean.
    public var kindsFound: Int { kinds.filter { $0.bytes > 0 }.count }

    /// One request per part of every row that is selected without the user asking. Rows the
    /// root helper cleans are not in here: the helper has its own task for them.
    public func defaultCleanRequests() -> [CleanRequest] {
        items.filter { $0.selected && $0.isCleanable }.flatMap { $0.requests() }
    }
}
