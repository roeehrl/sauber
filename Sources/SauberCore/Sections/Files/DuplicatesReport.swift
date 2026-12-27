import Foundation

/// One file in a set of duplicates.
public struct DuplicateCopy: Sendable, Codable, Identifiable, Hashable {
    /// The full path. It is also the copy's identity.
    public var path: String
    /// The path as Sauber shows it: "~/Downloads/design-review.mov".
    public var displayPath: String
    public var created: Date
    public var modified: Date
    /// The file's length. Every copy in a set of identical files has the same.
    public var logicalBytes: Int64
    /// Space on disk.
    public var bytes: Int64
    /// What removing only this copy gives back. Less than `bytes` when it shares blocks
    /// with a clone.
    public var privateBytes: Int64
    /// Copies with the same value are APFS clones of each other: one set of blocks on disk.
    /// Nil for a file that shares nothing.
    public var cloneID: UInt64?
    /// How many files on the disk belong to that clone family, this one included, wherever
    /// they are. Nil when it is not known.
    public var cloneFamilySize: Int?
    /// How many names point at this file's data. With more than one, the data stays on
    /// disk when this name is removed.
    public var hardLinks: Int
    /// The file system's number for the file. Nil in the sample data.
    public var inode: UInt64?
    /// What the file belongs to and may be needed by where it is: "a code project", "the
    /// Music library". Nil for a file that stands on its own.
    public var partOf: String?

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var url: URL { URL(fileURLWithPath: path) }

    public init(
        path: String, displayPath: String, created: Date, modified: Date, logicalBytes: Int64, bytes: Int64,
        privateBytes: Int64? = nil, cloneID: UInt64? = nil, cloneFamilySize: Int? = nil, hardLinks: Int = 1,
        inode: UInt64? = nil, partOf: String? = nil
    ) {
        self.path = path
        self.displayPath = displayPath
        self.created = created
        self.modified = modified
        self.logicalBytes = logicalBytes
        self.bytes = bytes
        self.privateBytes = privateBytes ?? bytes
        self.cloneID = cloneID
        self.cloneFamilySize = cloneFamilySize
        self.hardLinks = hardLinks
        self.inode = inode
        self.partOf = partOf
    }

    /// Whether the file on disk is still the one the scan saw: the same plain file, of the
    /// same length, last changed at the same moment.
    public func isUnchangedOnDisk() -> Bool {
        FileIdentity.isUnchanged(path: path, modified: modified, logicalBytes: logicalBytes, inode: inode)
    }
}

/// Files that are the same: byte for byte, or photos that look alike.
public struct DuplicateSet: Sendable, Codable, Identifiable, Hashable {
    public enum Match: String, Codable, Sendable {
        /// Identical contents.
        case exact
        /// Photos that show the same picture.
        case similar
    }

    public var id: String
    public var match: Match
    /// The name the set is listed under: the name of its oldest copy.
    public var name: String
    public var kind: FileKind
    /// Oldest first.
    public var copies: [DuplicateCopy]
    /// A fact for the preview, such as a video's length. Only the sample data carries one:
    /// the app reads it from the file when the set is shown.
    public var detail: String?

    public init(id: String, match: Match, name: String, kind: FileKind, copies: [DuplicateCopy], detail: String? = nil) {
        self.id = id
        self.match = match
        self.name = name
        self.kind = kind
        self.copies = copies.sorted { ($0.created, $0.path) < ($1.created, $1.path) }
        self.detail = detail
    }

    /// The Kind column: "Video", or "XYZ file" for a type Sauber has no name for.
    public var kindTitle: String { FileKind.title(for: name) }

    /// The space one copy takes on disk. Similar photos differ in size: this is the largest.
    public var eachBytes: Int64 { copies.map(\.bytes).max() ?? 0 }

    public var sizesDiffer: Bool { Set(copies.map(\.logicalBytes)).count > 1 }

    /// The copy a rule keeps: the oldest or the newest by creation date. Copies made at the
    /// same moment are told apart by path, so the choice is the same every time.
    public func keeper(_ rule: SauberSettings.KeepDuplicate) -> DuplicateCopy? {
        switch rule {
        case .oldest: copies.min { ($0.created, $0.path) < ($1.created, $1.path) }
        case .newest: copies.max { ($0.created, $1.path) < ($1.created, $0.path) }
        }
    }

    /// Every copy but the one that stays.
    public func allRemovals(keeping keptID: String) -> Set<String> {
        Set(copies.map(\.id).filter { $0 != keptID })
    }

    /// The copies selected for the user when `keptID` stays. For identical files: every
    /// other copy whose removal gives space back. A clone of the kept copy, a clone of a file
    /// that is not in the set and a file with a hard link elsewhere give nothing back, so they
    /// are left unticked. So is a copy that is part of a code project or an app's library,
    /// because removing it could break what it is part of. For similar photos nothing is
    /// selected: only the user can tell which picture is the good one.
    public func defaultRemovals(keeping keptID: String) -> Set<String> {
        guard match == .exact, let kept = copies.first(where: { $0.id == keptID }) else { return [] }
        let spare = copies.filter { copy in
            copy.id != keptID && copy.partOf == nil && copy.hardLinks <= 1 && !(copy.cloneID != nil && copy.cloneID == kept.cloneID)
        }
        // Clones are judged as a family, because their shared blocks come back only together.
        let families = Dictionary(grouping: spare.filter { $0.cloneID != nil }, by: \.cloneID)
        let worthless = families.values.map { Set($0.map(\.id)) }.filter { frees(removing: $0) == 0 }
        return Set(spare.map(\.id)).subtracting(worthless.joined())
    }

    /// What removing the given copies gives back.
    ///
    /// APFS clones share one set of blocks. While one member of a clone family stays,
    /// removing the others returns only what each holds for itself, which for an untouched
    /// clone is nothing. When the whole family goes, the shared blocks are returned once,
    /// unless the file system counts a member the scan did not see, which keeps them. A file
    /// with another hard link returns nothing, because the other name keeps the data.
    public func frees(removing ids: Set<String>) -> Int64 {
        var total: Int64 = 0
        var families: [UInt64: [DuplicateCopy]] = [:]
        for copy in copies where copy.hardLinks <= 1 {
            if let family = copy.cloneID {
                families[family, default: []].append(copy)
            } else if ids.contains(copy.id) {
                total += copy.bytes
            }
        }
        for members in families.values {
            let going = members.filter { ids.contains($0.id) }
            guard !going.isEmpty else { continue }
            let own = going.reduce(Int64(0)) { $0 + $1.privateBytes }
            let familySize = members.compactMap(\.cloneFamilySize).max() ?? members.count
            if members.count > 1, going.count >= familySize, going.count == members.count, let largest = members.max(by: { $0.bytes < $1.bytes }) {
                total += max(largest.bytes - largest.privateBytes, 0) + own
            } else {
                total += own
            }
        }
        return total
    }

    /// Whether some of the copies share their storage, so that removing them frees less
    /// than their size.
    public var hasSharedStorage: Bool {
        copies.contains { $0.hardLinks > 1 || $0.cloneID != nil }
    }
}

/// Which copy of every set stays and which copies go. One copy of every set always stays:
/// the kept copy can never be marked to go, only handed its role to another copy.
public struct DuplicatePlan: Sendable, Equatable {
    public enum Coverage: Sendable, Equatable { case none, some, all }

    /// Set id to the id of the copy that stays.
    public private(set) var kept: [String: String] = [:]
    /// The copies marked to go.
    public private(set) var removing: Set<String> = []

    public init() {}

    /// The plan Sauber proposes: the rule picks the kept copy of every set, and the copies
    /// worth removing are marked.
    public init(sets: [DuplicateSet], keep rule: SauberSettings.KeepDuplicate) {
        for set in sets { reset(set, keep: rule) }
    }

    /// Back to what Sauber proposes for one set.
    public mutating func reset(_ set: DuplicateSet, keep rule: SauberSettings.KeepDuplicate) {
        removing.subtract(set.copies.map(\.id))
        guard let keeper = set.keeper(rule) else { return }
        kept[set.id] = keeper.id
        removing.formUnion(set.defaultRemovals(keeping: keeper.id))
    }

    /// The copy of a set that stays.
    public func keptID(in set: DuplicateSet) -> String? {
        if let id = kept[set.id], set.copies.contains(where: { $0.id == id }) { return id }
        return set.keeper(.oldest)?.id
    }

    public func isKept(_ copy: DuplicateCopy, in set: DuplicateSet) -> Bool {
        keptID(in: set) == copy.id
    }

    public func isRemoving(_ copy: DuplicateCopy, in set: DuplicateSet) -> Bool {
        removing.contains(copy.id) && !isKept(copy, in: set)
    }

    /// The copies of a set that are marked to go. Never the kept one.
    public func removals(in set: DuplicateSet) -> [DuplicateCopy] {
        let keptID = keptID(in: set)
        return set.copies.filter { removing.contains($0.id) && $0.id != keptID }
    }

    /// What the marked copies of a set give back.
    public func frees(_ set: DuplicateSet) -> Int64 {
        set.frees(removing: Set(removals(in: set).map(\.id)))
    }

    /// What a set gives back when every copy but the kept one goes.
    public func potentialFrees(_ set: DuplicateSet) -> Int64 {
        guard let keptID = keptID(in: set) else { return 0 }
        return set.frees(removing: set.allRemovals(keeping: keptID))
    }

    public func coverage(of set: DuplicateSet) -> Coverage {
        let count = removals(in: set).count
        if count == 0 { return .none }
        return count >= set.copies.count - 1 ? .all : .some
    }

    /// Ticks or unticks one copy. Ticking the kept copy hands its role to another copy
    /// first (one that was staying anyway, if there is one), so a set never loses its last
    /// copy.
    public mutating func toggle(_ copy: DuplicateCopy, in set: DuplicateSet) {
        guard set.copies.contains(where: { $0.id == copy.id }), let keptID = keptID(in: set) else { return }
        if copy.id == keptID {
            let others = set.copies.filter { $0.id != keptID }
            guard let heir = others.first(where: { !removing.contains($0.id) }) ?? others.first else { return }
            kept[set.id] = heir.id
            removing.remove(heir.id)
            removing.insert(copy.id)
        } else if removing.contains(copy.id) {
            removing.remove(copy.id)
        } else {
            removing.insert(copy.id)
        }
    }

    /// Makes the next copy the one that stays. If that copy was marked to go, the copy that
    /// stayed until now goes in its place.
    public mutating func swap(in set: DuplicateSet) {
        guard set.copies.count > 1, let keptID = keptID(in: set),
              let index = set.copies.firstIndex(where: { $0.id == keptID })
        else { return }
        let next = set.copies[(index + 1) % set.copies.count]
        kept[set.id] = next.id
        if removing.remove(next.id) != nil { removing.insert(keptID) }
    }

    /// Marks a whole set, or clears it. On: what Sauber proposes for it; where that is
    /// nothing (similar photos, copies that share storage or are part of a project), every
    /// copy but the kept one.
    public mutating func setRemoving(_ on: Bool, in set: DuplicateSet) {
        removing.subtract(set.copies.map(\.id))
        guard on, let keptID = keptID(in: set) else { return }
        kept[set.id] = keptID
        let proposed = set.defaultRemovals(keeping: keptID)
        removing.formUnion(proposed.isEmpty ? set.allRemovals(keeping: keptID) : proposed)
    }

    /// Marks exactly the copies named here and no other of the set. If the kept copy is among
    /// them, another one stays in its place. False, and nothing changes, when every copy is
    /// named: a set never loses its last one.
    public mutating func setRemoving(only ids: Set<String>, in set: DuplicateSet) -> Bool {
        guard let heir = set.copies.first(where: { !ids.contains($0.id) }), let keptID = keptID(in: set) else { return false }
        kept[set.id] = ids.contains(keptID) ? heir.id : keptID
        removing.subtract(set.copies.map(\.id))
        removing.formUnion(set.copies.map(\.id).filter(ids.contains))
        return true
    }

    /// Marks what Sauber proposes for a set and nothing more.
    public mutating func markProposed(in set: DuplicateSet) {
        removing.subtract(set.copies.map(\.id))
        guard let keptID = keptID(in: set) else { return }
        kept[set.id] = keptID
        removing.formUnion(set.defaultRemovals(keeping: keptID))
    }

    /// Forgets copies that are gone and sets that no longer exist.
    public mutating func prune(to sets: [DuplicateSet]) {
        let ids = Set(sets.flatMap { $0.copies.map(\.id) })
        removing.formIntersection(ids)
        let setIDs = Set(sets.map(\.id))
        kept = kept.filter { setIDs.contains($0.key) && ids.contains($0.value) }
    }

    /// How many copies are marked across `sets`, and what they give back.
    public func selection(in sets: [DuplicateSet]) -> (copies: Int, bytes: Int64) {
        var copies = 0
        var bytes: Int64 = 0
        for set in sets {
            let going = removals(in: set)
            guard !going.isEmpty else { continue }
            copies += going.count
            bytes += set.frees(removing: Set(going.map(\.id)))
        }
        return (copies, bytes)
    }

    /// What goes to the Trash, and what is left alone because the disk no longer matches
    /// the scan.
    public struct Removal: Sendable {
        public var requests: [CleanRequest]
        /// One line per copy or set that was left alone, saying why.
        public var skipped: [String]
    }

    /// The requests for the engine: one per marked copy, each to the Trash.
    ///
    /// With `checkingDisk`, every set is looked at again first. If the copy that stays is
    /// gone or has changed since the scan, nothing of that set is removed: the remaining
    /// copies may be the only ones left. A marked copy that has changed is left alone too,
    /// since it is no longer known to be a duplicate, and so is one that has become the kept
    /// copy itself under another path (a folder replaced by a link to the other one).
    public func removal(for sets: [DuplicateSet], checkingDisk: Bool) -> Removal {
        var out = Removal(requests: [], skipped: [])
        for set in sets {
            let going = removals(in: set)
            guard !going.isEmpty, let keptID = keptID(in: set),
                  let kept = set.copies.first(where: { $0.id == keptID })
            else { continue }
            if checkingDisk, !kept.isUnchangedOnDisk() {
                out.skipped.append(L("\(set.name): the copy that stays has changed since the scan, so nothing was removed"))
                continue
            }
            let keptFile = checkingDisk ? FileIdentity.number(path: kept.path) : nil
            if checkingDisk, keptFile == nil { continue }
            for copy in going {
                if checkingDisk, FileIdentity.number(path: copy.path) == keptFile {
                    out.skipped.append(L("\(copy.displayPath) is now the same file as the copy that stays and was left alone"))
                    continue
                }
                if checkingDisk, !copy.isUnchangedOnDisk() {
                    out.skipped.append(L("\(copy.displayPath) has changed since the scan and was left alone"))
                    continue
                }
                out.requests.append(CleanRequest(
                    id: set.id + ":" + copy.path, section: .duplicates, title: copy.name, paths: [copy.url],
                    method: .trash))
            }
        }
        return out
    }
}

/// What a scan of Duplicates found.
public struct DuplicatesReport: SectionReport {
    public static let section = SectionID.duplicates
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?
    /// Sets of identical files, the ones that free the most first.
    public var exact: [DuplicateSet]
    /// Sets of photos that look alike.
    public var similar: [DuplicateSet]
    /// The rule the totals were worked out with.
    public var keep: SauberSettings.KeepDuplicate
    /// Folders the scan could not read, as they are displayed.
    public var unreadable: [String]
    /// Photos left out of the similar-photo search because there were more than it compares.
    public var photosSkipped: Int

    public init(
        totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil,
        exact: [DuplicateSet] = [], similar: [DuplicateSet] = [], keep: SauberSettings.KeepDuplicate = .oldest,
        unreadable: [String] = [], photosSkipped: Int = 0
    ) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
        self.exact = exact
        self.similar = similar
        self.keep = keep
        self.unreadable = unreadable
        self.photosSkipped = photosSkipped
    }

    /// A report of the given sets. The totals are what Sauber's proposal for the identical
    /// files would free; all of it counts as worth a look. Similar photos add nothing,
    /// because none of them is selected for the user.
    public static func found(
        exact: [DuplicateSet], similar: [DuplicateSet], keep: SauberSettings.KeepDuplicate,
        unreadable: [String] = [], photosSkipped: Int = 0
    ) -> DuplicatesReport {
        let plan = DuplicatePlan(sets: exact, keep: keep)
        let (copies, bytes) = plan.selection(in: exact)
        // The headline counts the sets those copies are in, not sets with nothing to gain.
        let affected = exact.count { plan.coverage(of: $0) != .none }
        return DuplicatesReport(
            totals: SectionTotals(foundBytes: bytes, safeBytes: 0, reviewBytes: bytes, items: copies),
            headline: headline(copies: copies, sets: copies > 0 ? affected : exact.count),
            exact: exact, similar: similar, keep: keep, unreadable: unreadable, photosSkipped: photosSkipped)
    }

    /// "125 copies in 87 sets"
    public static func headline(copies: Int, sets: Int) -> String {
        guard sets > 0 else { return L("No identical files found") }
        // Sets whose copies share their storage or are part of something: nothing is proposed.
        guard copies > 0 else {
            return L("\(sets) sets of identical files, nothing selected")
        }
        // Two counts: the sets are worded on their own, with their "in", so that each count
        // gets the forms its language has for it.
        let inSets = L("in \(sets) sets")
        return L("\(copies) copies \(inSets)")
    }

    /// How many files are in the sets of identical files.
    public var exactFiles: Int { exact.reduce(0) { $0 + $1.copies.count } }
    public var similarPhotos: Int { similar.reduce(0) { $0 + $1.copies.count } }

    /// Takes copies out of the report, after they went to the Trash. A set left with one
    /// copy is no longer a set. The totals follow.
    public mutating func remove(copies gone: Set<String>, keep rule: SauberSettings.KeepDuplicate) {
        func remaining(_ sets: [DuplicateSet]) -> [DuplicateSet] {
            sets.compactMap { set in
                var set = set
                set.copies.removeAll { gone.contains($0.id) }
                return set.copies.count > 1 ? set : nil
            }
        }
        self = .found(
            exact: remaining(exact), similar: remaining(similar), keep: rule, unreadable: unreadable,
            photosSkipped: photosSkipped)
    }
}
