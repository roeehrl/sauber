import Foundation

/// One block of the Disk Map: a folder, a file, or a handful of small things taken together.
///
/// A node knows how much of what it holds is in each state. For a folder those three figures
/// are the sums of everything below it, whether or not the things below are listed in
/// `children`.
public struct DiskMapNode: Sendable, Codable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case folder
        case file
        /// "20 smaller items": the things in a folder that are too small to list one by one.
        case smaller
        /// A share of a folder that is all in one state, without being a folder of its own:
        /// "Old simulators", or the rest of a folder beside its build folders.
        case part
    }

    /// The path for a folder or a file. Made up, but unique, for the other kinds.
    public var id: String
    /// What the block is called. Empty for a part that has no name of its own.
    public var name: String
    /// Where it is on disk. For `smaller` and `part` this is the folder they are in.
    public var path: String
    public var kind: Kind
    /// Space taken on disk. Always `keepBytes + reviewBytes + safeBytes`.
    public var bytes: Int64
    public var keepBytes: Int64
    public var reviewBytes: Int64
    public var safeBytes: Int64
    /// The biggest things inside, largest first, with the rest folded into one `smaller` node.
    public var children: [DiskMapNode]
    /// False while a folder has been measured but what is inside has not been listed yet.
    public var childrenLoaded: Bool
    /// How many folders and files are directly inside.
    public var folders: Int
    public var files: Int
    /// For `smaller`: how many things were taken together.
    public var itemCount: Int
    /// The folder itself could not be opened, so its size is only what could be measured.
    public var unreadable: Bool
    /// How many things below could not be read.
    public var unreadableInside: Int
    /// The section that deals with everything in it that can be cleared, when it is one.
    public var section: SectionID?
    /// Why it is safe to clear or worth a look, when all of it is in that one state.
    public var reason: String?

    public init(
        id: String, name: String, path: String, kind: Kind = .folder, bytes: Int64 = 0,
        keepBytes: Int64 = 0, reviewBytes: Int64 = 0, safeBytes: Int64 = 0, children: [DiskMapNode] = [],
        childrenLoaded: Bool = true, folders: Int = 0, files: Int = 0, itemCount: Int = 0,
        unreadable: Bool = false, unreadableInside: Int = 0, section: SectionID? = nil, reason: String? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.kind = kind
        self.bytes = bytes
        self.keepBytes = keepBytes
        self.reviewBytes = reviewBytes
        self.safeBytes = safeBytes
        self.children = children
        self.childrenLoaded = childrenLoaded
        self.folders = folders
        self.files = files
        self.itemCount = itemCount
        self.unreadable = unreadable
        self.unreadableInside = unreadableInside
        self.section = section
        self.reason = reason
    }

    /// A node whose bytes are all in one state.
    public init(
        id: String, name: String, path: String, kind: Kind, bytes: Int64, state: SafetyState,
        section: SectionID? = nil, reason: String? = nil
    ) {
        self.init(id: id, name: name, path: path, kind: kind, section: section, reason: reason)
        add(bytes, state)
    }

    // MARK: - Sizes and states

    public var url: URL { URL(fileURLWithPath: path) }

    public func bytes(in state: SafetyState) -> Int64 {
        switch state {
        case .keep: keepBytes
        case .review: reviewBytes
        case .safe: safeBytes
        }
    }

    public mutating func add(_ amount: Int64, _ state: SafetyState) {
        bytes += amount
        switch state {
        case .keep: keepBytes += amount
        case .review: reviewBytes += amount
        case .safe: safeBytes += amount
        }
    }

    /// The one state everything in it is in, or nil when it holds more than one.
    public var uniformState: SafetyState? {
        let filled = SafetyState.allCases.filter { bytes(in: $0) > 0 }
        if filled.isEmpty { return .keep }
        return filled.count == 1 ? filled[0] : nil
    }

    public var isMixed: Bool { uniformState == nil }

    /// The state most of it is in.
    public var dominantState: SafetyState {
        var best = SafetyState.keep
        for state in SafetyState.allCases where bytes(in: state) > bytes(in: best) { best = state }
        return best
    }

    /// What can be cleared without a second thought plus what is worth a look.
    public var clearableBytes: Int64 { safeBytes + reviewBytes }

    // MARK: - Names

    /// A name to show in a list. Parts without a name of their own are "Everything else".
    public var title: String {
        if !name.isEmpty { return name }
        switch kind {
        case .part: return "Everything else"
        case .smaller: return Self.smallerName(itemCount)
        case .folder, .file: return (path as NSString).lastPathComponent
        }
    }

    public static func smallerName(_ count: Int) -> String {
        count == 1 ? "1 smaller item" : "\(ByteFormat.count(count)) smaller items"
    }

    // MARK: - The tree

    /// The children that take space, largest first. Equal sizes keep the order they are in.
    public var sortedChildren: [DiskMapNode] {
        Self.largestFirst(children.filter { $0.bytes > 0 || $0.unreadable })
    }

    public static func largestFirst(_ nodes: [DiskMapNode]) -> [DiskMapNode] {
        nodes.enumerated()
            .sorted { $0.element.bytes != $1.element.bytes ? $0.element.bytes > $1.element.bytes : $0.offset < $1.offset }
            .map(\.element)
    }

    /// Whether it is a folder the map can go into.
    public var canZoom: Bool {
        guard kind == .folder, !unreadable else { return false }
        return childrenLoaded ? !children.isEmpty : bytes > 0
    }

    /// The node reached by following ids down from here. An empty trail is the node itself.
    public func node(at trail: some Collection<String>) -> DiskMapNode? {
        guard let first = trail.first else { return self }
        guard let child = children.first(where: { $0.id == first }) else { return nil }
        return child.node(at: trail.dropFirst())
    }

    /// The tree with the node at the end of `trail` swapped for another. The sizes of the
    /// folders above are left as they were measured.
    public func replacing(at trail: some Collection<String>, with node: DiskMapNode) -> DiskMapNode {
        guard let first = trail.first else { return node }
        var copy = self
        if let i = copy.children.firstIndex(where: { $0.id == first }) {
            copy.children[i] = copy.children[i].replacing(at: trail.dropFirst(), with: node)
        }
        return copy
    }

    /// The ids that lead from here down to the folder or file at `wanted`, or nil if it is
    /// not listed in this tree.
    public func trail(toPath wanted: String) -> [String]? {
        if path == wanted, kind == .folder || kind == .file { return [] }
        for child in children {
            if let rest = child.trail(toPath: wanted) { return [child.id] + rest }
        }
        return nil
    }

    /// Whether a folder within `levels` levels of here still has to be listed before the map
    /// can draw what is inside it. Only folders that hold more than one state count: a folder
    /// that is all in one state is drawn as one block.
    public func needsListing(levels: Int, isRoot: Bool = true) -> Bool {
        guard kind == .folder, !unreadable, levels > 0 else { return false }
        if !isRoot, !isMixed { return false }
        if !childrenLoaded { return bytes > 0 }
        return children.contains { $0.needsListing(levels: levels - 1, isRoot: false) }
    }

    /// The shares of a folder by state, for a folder that holds more than one state and whose
    /// children are not listed. The largest share carries `largestName`.
    public func parts(largestName: String = "") -> [DiskMapNode] {
        let shares = SafetyState.allCases
            .filter { bytes(in: $0) > 0 }
            .map { state in
                DiskMapNode(
                    id: "\(id)#\(state.rawValue)", name: "", path: path, kind: .part, bytes: bytes(in: state),
                    state: state, section: state == .keep ? nil : section)
            }
        var sorted = Self.largestFirst(shares)
        if !sorted.isEmpty { sorted[0].name = largestName }
        return sorted
    }

    /// Bytes that have no state yet: only while a scan runs, for build folders whose project
    /// has not been dated.
    var undecidedBytes: Int64 { bytes - keepBytes - reviewBytes - safeBytes }

    /// Gives every byte below that has no state yet a state. Used once the project around a
    /// build folder has been dated. What already has a state stays as it is. While a scan
    /// runs, an undecided node carries the id of its pattern where its reason belongs;
    /// `reason` turns the id into the words.
    mutating func settle(_ state: SafetyState, reason words: (String) -> String?) {
        let waiting = undecidedBytes
        guard waiting > 0 else { return }
        bytes -= waiting
        add(waiting, state)
        reason = isMixed ? nil : reason.flatMap(words)
        for i in children.indices { children[i].settle(state, reason: words) }
    }
}
