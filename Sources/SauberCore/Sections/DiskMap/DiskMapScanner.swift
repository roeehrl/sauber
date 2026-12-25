import Darwin
import Foundation
import Synchronization

/// Measures a folder and everything in it, and sorts what it finds into keep, worth a look
/// and safe to clear. It only reads.
///
/// The folders directly inside, and the ones inside those, are measured side by side. Each
/// of them is read in one pass that adds up sizes on the way: the pass knows the state of
/// every byte it meets, so a folder's three sums are right even where the tree it returns
/// stops listing children.
public struct DiskMapScanner: Sendable {
    public let context: AppContext

    /// How many levels below the scanned folder are listed. The map draws three at a time,
    /// so four lets the user go one folder down before anything has to be read again.
    public static let levels = 4
    /// How many of a folder's children are listed one by one. The rest become one
    /// "N smaller items" node.
    public static let childLimit = 13

    public init(context: AppContext) {
        self.context = context
    }

    /// Reads the home folder and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DiskMapReport {
        await scan(detail: { progress($0.path) })
    }

    /// The same scan, reporting how much has been measured as it goes.
    public func scan(detail: @escaping @Sendable (DiskMapProgress) -> Void) async -> DiskMapReport {
        if context.isDemo { return .demo() }
        let root = await tree(of: context.env.home, progress: detail)
        return DiskMapReport(root: root, volume: VolumeInfo.startup(context.env), units: context.settings.value.units)
    }

    /// The tree of one folder, `levels` levels deep. This is also what loads the levels
    /// below a folder the user goes into. A scan that is cancelled returns what it has; the
    /// caller is expected to throw that away.
    public func tree(
        of folder: URL, levels: Int = DiskMapScanner.levels,
        progress: @escaping @Sendable (DiskMapProgress) -> Void = { _ in }
    ) async -> DiskMapNode {
        let url = folder.standardizedFileURL
        let empty = DiskMapNode(id: url.path, name: url.lastPathComponent, path: url.path, unreadable: true)
        if context.isDemo {
            // The demo never touches the disk: it answers from the sample tree.
            let demo = DiskMapDemo.tree()
            return demo.trail(toPath: url.path).flatMap { demo.node(at: $0) } ?? empty
        }
        let env = context.env
        let classifier = DiskMapClassifier(env: env, settings: context.settings.value)
        let plan = DiskMapPlan(
            classifier: classifier, levels: max(levels, 1), childLimit: Self.childLimit,
            // On the startup disk the same files are also reachable below these. Going in
            // there would count the disk twice.
            skipped: env.isRealRoot ? ["/System/Volumes", "/.nofollow", "/.resolve", "/.vol"] : [],
            devices: Self.devices(for: url, env: env), links: DiskMapLinks())
        let gate = DiskMapGate(width: min(8, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)))
        let measured = await measure(
            url, level: 0, origin: .root(classifier.start(at: url)), fanOut: 2, plan: plan, gate: gate,
            progress: { [env] p in
                var p = p
                p.path = env.display(URL(fileURLWithPath: p.path))
                progress(p)
            })
        return measured.node ?? empty
    }

    /// The device numbers that belong to the disk a folder is on. The startup disk is two
    /// volumes shown as one: the sealed system, and the data that is mounted into it.
    private static func devices(for folder: URL, env: SystemEnvironment) -> Set<Int32> {
        var out = Set<Int32>()
        for path in env.isRealRoot && folder.path == "/" ? ["/", "/System/Volumes/Data"] : [folder.path] {
            var st = stat()
            if lstat(path, &st) == 0 { out.insert(Int32(st.st_dev)) }
        }
        return out
    }

    /// Measures one folder. While `fanOut` is above zero the folders in it are measured as
    /// tasks of their own; below that, one pass reads the whole folder.
    private func measure(
        _ url: URL, level: Int, origin: DiskMapFrame.Origin, fanOut: Int, plan: DiskMapPlan, gate: DiskMapGate,
        progress: (@Sendable (DiskMapProgress) -> Void)? = nil
    ) async -> DiskMapMeasured {
        guard fanOut > 0, !Task.isCancelled else {
            return await gate.run { DiskMapWalker(plan: plan).walk(url, level: level, origin: origin) }
        }

        // What is directly inside, without going further down.
        var folderEntry: DiskMapEntry?
        var cannotList = false
        var inside: [DiskMapEntry] = []
        FSScan.walk(url) { e in
            if e.depth == 0 {
                if e.kind == .unreadable { cannotList = true } else { folderEntry = DiskMapEntry(e) }
                return .proceed
            }
            inside.append(DiskMapEntry(e))
            return .skipChildren
        }
        guard let folderEntry, folderEntry.kind == .folder, plan.enters(folderEntry.path, device: folderEntry.device) else {
            // A file, a folder that is not there, or one that is not entered: the plain pass
            // deals with all of those.
            return await gate.run { DiskMapWalker(plan: plan).walk(url, level: level, origin: origin) }
        }

        var frame = DiskMapFrame(folderEntry, name: url.lastPathComponent, level: level, origin: origin, plan: plan)
        frame.unreadable = cannotList
        let handed = frame.handed
        let subfolders = inside.filter { $0.kind == .folder }
        for e in inside where e.kind != .folder {
            if e.kind == .unreadable { frame.noteUnreadable() } else { frame.add(file: e, plan: plan) }
        }

        var waitingFor = Set(subfolders.map(\.path))
        var done = 0
        var measuredBytes = frame.sums.total
        progress?(DiskMapProgress(
            path: subfolders.first?.path ?? folderEntry.path, measuredBytes: measuredBytes, finished: 0, total: subfolders.count))
        await withTaskGroup(of: (String, DiskMapMeasured).self) { group in
            for e in subfolders {
                group.addTask {
                    let m = await measure(
                        URL(fileURLWithPath: e.path), level: level + 1, origin: .child(handed), fanOut: fanOut - 1,
                        plan: plan, gate: gate)
                    return (e.path, m)
                }
            }
            for await (path, m) in group {
                frame.absorb(m)
                waitingFor.remove(path)
                done += 1
                measuredBytes += m.sums.total
                // The folders that take longest are the ones still being read: name one.
                progress?(DiskMapProgress(
                    path: waitingFor.min() ?? folderEntry.path, measuredBytes: measuredBytes, finished: done,
                    total: subfolders.count))
            }
        }
        return frame.close(plan: plan)
    }
}

// MARK: - The pieces of a scan

/// What a scan needs to know all the way down.
struct DiskMapPlan: Sendable {
    let classifier: DiskMapClassifier
    /// Folders this many levels below the scanned one still become nodes; the levels above
    /// that also list their children.
    let levels: Int
    let childLimit: Int
    /// Folders that are counted but not entered.
    let skipped: Set<String>
    /// The volumes the scan stays on. Every folder measured as a task of its own starts a
    /// walk of its own, so the walk cannot tell by itself that a folder is another disk.
    let devices: Set<Int32>
    /// The files with several names that the scan has met so far.
    let links: DiskMapLinks

    /// Whether to go into a folder: not into another disk that is mounted there, and not
    /// into a place that shows the same files a second time.
    func enters(_ path: String, device: Int32) -> Bool {
        devices.contains(device) && !skipped.contains(path)
    }
}

/// Remembers the files with more than one name that a scan has met, so each is counted
/// once however many of its names the scan comes across, and whichever task meets them.
final class DiskMapLinks: Sendable {
    private let seen = Mutex<Set<UInt64>>([])

    /// True the first time a file is met.
    func isFirstSight(of inode: UInt64) -> Bool {
        seen.withLock { $0.insert(inode).inserted }
    }
}

/// Lets only so many folders be read at once, so a scan does not take every thread the app
/// has.
actor DiskMapGate {
    private var free: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(width: Int) {
        free = max(width, 1)
    }

    private func enter() async {
        if free > 0 {
            free -= 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func leave() {
        if waiters.isEmpty { free += 1 } else { waiters.removeFirst().resume() }
    }

    /// Runs `work` once a place is free. The work reads the disk and blocks while it does.
    nonisolated func run<T: Sendable>(_ work: @Sendable () -> T) async -> T {
        await enter()
        let result = work()
        await leave()
        return result
    }
}

/// Bytes by state while a scan adds them up.
struct DiskMapSums: Sendable, Equatable {
    var keep: Int64 = 0
    var review: Int64 = 0
    var safe: Int64 = 0
    /// Inside a build folder whose project has not been dated yet: safe or worth a look,
    /// to be settled when the scan leaves the project.
    var undecided: Int64 = 0

    var total: Int64 { keep + review + safe + undecided }

    mutating func add(_ bytes: Int64, _ state: SafetyState?) {
        switch state {
        case .keep: keep += bytes
        case .review: review += bytes
        case .safe: safe += bytes
        case nil: undecided += bytes
        }
    }

    mutating func add(_ other: DiskMapSums) {
        keep += other.keep
        review += other.review
        safe += other.safe
        undecided += other.undecided
    }

    mutating func add(_ node: DiskMapNode) {
        keep += node.keepBytes
        review += node.reviewBytes
        safe += node.safeBytes
        undecided += node.bytes - node.keepBytes - node.reviewBytes - node.safeBytes
    }

    /// Puts what was undecided into a state. What is already decided stays: inside a build
    /// folder that is what the user excluded.
    mutating func settle(_ state: SafetyState) {
        let waiting = undecided
        undecided = 0
        add(waiting, state)
    }
}

/// Which section deals with what can be cleared below a folder: none, exactly one, or more
/// than one. Only "exactly one" gives the screen something to offer.
enum DiskMapSectionMix: Sendable, Equatable {
    case none
    case one(SectionID)
    case several

    mutating func add(_ section: SectionID?) {
        guard let section else { return }
        switch self {
        case .none: self = .one(section)
        case .one(let mine): if mine != section { self = .several }
        case .several: break
        }
    }

    mutating func merge(_ other: DiskMapSectionMix) {
        switch other {
        case .none: break
        case .one(let section): add(section)
        case .several: self = .several
        }
    }

    var single: SectionID? {
        if case .one(let section) = self { return section }
        return nil
    }
}

/// The two verdicts a build folder can end up with.
struct DiskMapWaiting: Sendable, Equatable {
    var stale: DiskMapVerdict
    var fresh: DiskMapVerdict
}

/// What measuring one folder produced.
struct DiskMapMeasured: Sendable {
    /// The folder as a node, or nil below the levels the tree keeps.
    var node: DiskMapNode?
    var sums: DiskMapSums
    var mix: DiskMapSectionMix
    /// The latest change to anything in it.
    var newest: Date?
    /// Set for a build folder whose state the folder around it still has to decide.
    var waiting: DiskMapWaiting?
    /// How many things in it, itself included, could not be read.
    var unreadable: Int
}

/// The few facts about a file or folder that a scan needs, in a form that can be handed
/// from one task to another.
struct DiskMapEntry: Sendable {
    let path: String
    let kind: FSEntry.Kind
    let bytes: Int64
    let modified: Date
    let accessed: Date
    let created: Date
    let inode: UInt64
    let device: Int32
    let links: Int
    let depth: Int

    init(_ e: FSEntry) {
        path = e.path
        kind = e.kind
        bytes = e.bytes
        modified = e.modified
        accessed = e.accessed
        created = e.created
        inode = e.inode
        device = e.device
        links = e.links
        depth = e.depth
    }

    var name: String { Self.lastName(path) }

    /// The last name of a path, without bridging to NSString for every file of a scan.
    static func lastName(_ path: String) -> String {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { return path }
        let after = path.utf8.index(after: slash)
        return after == path.utf8.endIndex ? path : String(path[after...])
    }
}

/// A folder's children while they are collected: the biggest are kept as they are, the rest
/// are added up as "smaller items". Keeps a folder with a hundred thousand files from
/// holding a hundred thousand nodes.
struct DiskMapChildBag {
    let limit: Int
    private var kept: [DiskMapNode] = []
    private var foldedCount = 0
    private var folded = DiskMapSums()
    private var foldedMix = DiskMapSectionMix.none
    private var foldedUnreadable = 0

    /// Folders that could not be read are listed even when they are small, so the map can
    /// say so. This many at most.
    private static let unreadableKept = 8

    init(limit: Int) {
        self.limit = max(limit, 1)
    }

    mutating func add(_ node: DiskMapNode) {
        kept.append(node)
        if kept.count >= max(limit * 16, 64) { compact() }
    }

    private mutating func compact() {
        guard kept.count > limit else { return }
        kept.sort { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }
        var stay: [DiskMapNode] = []
        var unreadable = 0
        for (i, node) in kept.enumerated() {
            if i < limit {
                stay.append(node)
            } else if node.unreadable, unreadable < Self.unreadableKept {
                unreadable += 1
                stay.append(node)
            } else {
                foldedCount += 1
                folded.add(node)
                if node.clearableBytes > 0 { foldedMix.add(node.section) }
                foldedUnreadable += node.unreadableInside + (node.unreadable ? 1 : 0)
            }
        }
        kept = stay
    }

    /// The children, largest first, with what was folded as the last node of its size.
    mutating func finish(parent: String) -> [DiskMapNode] {
        compact()
        var out = kept
        if foldedCount > 0, folded.total > 0 {
            out.append(DiskMapNode(
                id: parent + "//smaller", name: DiskMapNode.smallerName(foldedCount), path: parent, kind: .smaller,
                bytes: folded.total, keepBytes: folded.keep, reviewBytes: folded.review, safeBytes: folded.safe,
                itemCount: foldedCount, unreadableInside: foldedUnreadable, section: foldedMix.single))
        }
        return DiskMapNode.largestFirst(out)
    }
}

/// One folder while a scan is inside it.
struct DiskMapFrame {
    /// How a folder comes to be scanned: as the folder the scan was asked for, or as
    /// something inside a folder that is being scanned.
    enum Origin: Sendable {
        case root(DiskMapClassifier.Start)
        case child(Handed)
    }

    /// What a folder hands down to the things in it.
    struct Handed: Sendable {
        var cursor: DiskMapClassifier.Cursor
        /// The verdict everything inside inherits, unless a deeper pattern says otherwise.
        var verdict: DiskMapVerdict?
        /// Inside a build folder that is waiting for its project's age.
        var undecided: Bool
    }

    let path: String
    let name: String
    /// How deep the folder is in the pass that reads it.
    let depth: Int
    /// How many levels below the scanned folder it is.
    let level: Int
    let handed: Handed
    let waiting: DiskMapWaiting?
    private(set) var sums = DiskMapSums()
    private var mix = DiskMapSectionMix.none
    private var newest: Date?
    private var folders = 0
    private var files = 0
    var unreadable = false
    private var unreadableInside = 0
    private var bag: DiskMapChildBag?
    private let keepsNode: Bool
    /// Build folders directly inside, held back until this folder's age is known.
    private var held: [DiskMapMeasured] = []

    init(_ e: DiskMapEntry, name: String, level: Int, origin: Origin, plan: DiskMapPlan) {
        self.path = e.path
        self.name = name
        self.depth = e.depth
        self.level = level
        switch origin {
        case .root(let start):
            handed = Handed(cursor: start.cursor, verdict: start.verdict, undecided: false)
            waiting = nil
        case .child(let above):
            let cursor = plan.classifier.step(above.cursor, into: name)
            if cursor.excluded {
                // What the user excluded is kept, whatever the folders above it are.
                handed = Handed(cursor: cursor, verdict: nil, undecided: false)
                waiting = nil
            } else if above.undecided {
                handed = Handed(cursor: cursor, verdict: nil, undecided: true)
                waiting = nil
            } else {
                switch plan.classifier.ruling(cursor, path: e.path, name: name, inherited: above.verdict != nil) {
                case .fixed(let verdict):
                    handed = Handed(cursor: cursor, verdict: verdict, undecided: false)
                    waiting = nil
                case .byProjectAge(let stale, let fresh):
                    handed = Handed(cursor: cursor, verdict: nil, undecided: true)
                    waiting = DiskMapWaiting(stale: stale, fresh: fresh)
                case nil:
                    handed = Handed(cursor: cursor, verdict: above.verdict, undecided: false)
                    waiting = nil
                }
            }
        }
        keepsNode = level <= plan.levels
        bag = level < plan.levels ? DiskMapChildBag(limit: plan.childLimit) : nil
        newest = e.modified
        count(e.bytes, handed.verdict)
    }

    /// Adds bytes to the state a verdict puts them in. No verdict means keep, or undecided
    /// inside a build folder that is waiting.
    private mutating func count(_ bytes: Int64, _ verdict: DiskMapVerdict?) {
        if handed.undecided {
            sums.add(bytes, nil)
        } else if let verdict {
            sums.add(bytes, verdict.state)
            if bytes > 0, verdict.state != .keep { mix.add(verdict.section) }
        } else {
            sums.add(bytes, .keep)
        }
    }

    /// A file, a link or anything else that is not a folder, directly inside.
    mutating func add(file e: DiskMapEntry, plan: DiskMapPlan) {
        files += 1
        newest = max(newest ?? e.modified, e.modified)
        // A file with several names takes its room once.
        let again = e.kind == .file && e.links > 1 && !plan.links.isFirstSight(of: e.inode)
        let bytes = again ? 0 : e.bytes
        var verdict = handed.verdict
        if verdict == nil, !handed.undecided, e.kind == .file {
            verdict = plan.classifier.fileVerdict(
                handed.cursor, path: e.path, bytes: e.bytes, modified: e.modified, accessed: e.accessed, created: e.created)
        }
        count(bytes, verdict)
        guard bag != nil, bytes > 0 else { return }
        var node = DiskMapNode(id: e.path, name: e.name, path: e.path, kind: .file, bytes: bytes)
        if !handed.undecided {
            let state = verdict?.state ?? .keep
            node.bytes = 0
            node.add(bytes, state)
            if state != .keep {
                node.section = verdict?.section
                node.reason = verdict?.reason
            }
        }
        bag?.add(node)
    }

    /// Something directly inside could not be read.
    mutating func noteUnreadable() {
        unreadableInside += 1
    }

    /// A folder directly inside has been measured.
    mutating func absorb(_ m: DiskMapMeasured) {
        folders += 1
        if m.waiting != nil { held.append(m) } else { merge(m) }
    }

    private mutating func merge(_ m: DiskMapMeasured) {
        sums.add(m.sums)
        mix.merge(m.mix)
        if let n = m.newest { newest = max(newest ?? n, n) }
        unreadableInside += m.unreadable
        if let node = m.node { bag?.add(node) }
    }

    /// The scan has left the folder: settles the build folders in it and adds everything up.
    mutating func close(plan: DiskMapPlan) -> DiskMapMeasured {
        // A build folder is stale when neither the project around it nor anything in the
        // build folder itself changed after the cut-off. Without a date it counts as fresh.
        let own = newest
        for var m in held {
            guard let waiting = m.waiting else { continue }
            let latest = [own, m.newest].compactMap { $0 }.max()
            let stale = latest.map { $0 < plan.classifier.staleCutoff } ?? false
            let verdict = stale ? waiting.stale : waiting.fresh
            m.mix = .none
            if m.sums.undecided > 0 { m.mix.add(verdict.section) }
            m.sums.settle(verdict.state)
            m.node?.settle(verdict)
            m.waiting = nil
            // What is in a build folder says nothing about when the project above was last
            // worked on.
            m.newest = nil
            merge(m)
        }
        held = []

        var node: DiskMapNode?
        if keepsNode {
            var n = DiskMapNode(id: path, name: name, path: path, kind: .folder)
            n.bytes = sums.total
            n.keepBytes = sums.keep
            n.reviewBytes = sums.review
            n.safeBytes = sums.safe
            var listed = bag
            n.children = listed?.finish(parent: path) ?? []
            n.childrenLoaded = listed != nil || folders + files == 0
            n.folders = folders
            n.files = files
            n.unreadable = unreadable
            n.unreadableInside = unreadableInside
            n.section = mix.single
            if let verdict = handed.verdict, sums.total > 0 {
                // A folder that has a verdict of its own names the section that goes with
                // it, even where something inside belongs to another section.
                if n.bytes(in: verdict.state) > 0 { n.section = verdict.section }
                if n.bytes(in: verdict.state) == sums.total { n.reason = verdict.reason }
            }
            node = n
        }
        return DiskMapMeasured(
            node: node, sums: sums, mix: mix, newest: newest, waiting: waiting,
            unreadable: unreadableInside + (unreadable ? 1 : 0))
    }
}

/// Reads one folder and everything below it in a single pass.
struct DiskMapWalker {
    let plan: DiskMapPlan

    func walk(_ url: URL, level: Int, origin: DiskMapFrame.Origin) -> DiskMapMeasured {
        // The folders the pass is inside, outermost first.
        var stack: [DiskMapFrame] = []
        var result: DiskMapMeasured?

        func closeTop() {
            var frame = stack.removeLast()
            let measured = frame.close(plan: plan)
            if stack.isEmpty { result = measured } else { stack[stack.count - 1].absorb(measured) }
        }

        FSScan.walk(url) { e in
            // A folder that cannot be listed is met twice: once as a folder, then as
            // something unreadable with the same path.
            if e.kind == .unreadable, let top = stack.last, top.depth == e.depth, top.path == e.path {
                stack[stack.count - 1].unreadable = true
                return .proceed
            }
            // Everything at this depth or deeper is behind us.
            while let top = stack.last, top.depth >= e.depth { closeTop() }

            switch e.kind {
            case .folder:
                let entry = DiskMapEntry(e)
                if let top = stack.last {
                    stack.append(DiskMapFrame(
                        entry, name: entry.name, level: top.level + 1, origin: .child(top.handed), plan: plan))
                } else {
                    stack.append(DiskMapFrame(entry, name: url.lastPathComponent, level: level, origin: origin, plan: plan))
                }
                return plan.enters(e.path, device: e.device) ? .proceed : .skipChildren
            case .file, .symlink, .other:
                if stack.isEmpty {
                    // The scan was asked for a file, not a folder.
                    let entry = DiskMapEntry(e)
                    var sums = DiskMapSums()
                    sums.add(e.bytes, .keep)
                    result = DiskMapMeasured(
                        node: DiskMapNode(id: e.path, name: entry.name, path: e.path, kind: .file, bytes: e.bytes, state: .keep),
                        sums: sums, mix: .none, newest: e.modified, waiting: nil, unreadable: 0)
                } else {
                    stack[stack.count - 1].add(file: DiskMapEntry(e), plan: plan)
                }
            case .unreadable:
                if stack.isEmpty {
                    result = DiskMapMeasured(
                        node: DiskMapNode(id: e.path, name: url.lastPathComponent, path: e.path, unreadable: true),
                        sums: DiskMapSums(), mix: .none, newest: nil, waiting: nil, unreadable: 1)
                } else {
                    stack[stack.count - 1].noteUnreadable()
                }
            }
            return .proceed
        }
        while !stack.isEmpty { closeTop() }
        return result ?? DiskMapMeasured(
            node: DiskMapNode(id: url.path, name: url.lastPathComponent, path: url.path, unreadable: true),
            sums: DiskMapSums(), mix: .none, newest: nil, waiting: nil, unreadable: 1)
    }
}
