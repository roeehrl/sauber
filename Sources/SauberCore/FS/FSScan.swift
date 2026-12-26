import Darwin
import Foundation

/// The size of a file or of everything in a folder.
public struct FSMeasure: Sendable, Codable, Equatable {
    /// Space taken on disk. This is the figure Sauber shows.
    public var bytes: Int64 = 0
    /// The files' own lengths added up.
    public var logicalBytes: Int64 = 0
    public var files: Int = 0
    public var folders: Int = 0
    public var newest: Date?
    public var oldest: Date?
    /// Things that could not be read (no permission, vanished meanwhile).
    public var unreadable: Int = 0

    public init() {}

    public static let zero = FSMeasure()

    public mutating func add(_ other: FSMeasure) {
        bytes += other.bytes
        logicalBytes += other.logicalBytes
        files += other.files
        folders += other.folders
        unreadable += other.unreadable
        if let n = other.newest { newest = max(newest ?? n, n) }
        if let o = other.oldest { oldest = min(oldest ?? o, o) }
    }
}

/// One thing met during a walk of a folder.
public struct FSEntry {
    public enum Kind: Sendable { case file, folder, symlink, other, unreadable }

    public let path: String
    public let kind: Kind
    /// Space taken on disk.
    public let bytes: Int64
    public let logicalBytes: Int64
    public let modified: Date
    public let accessed: Date
    public let created: Date
    public let inode: UInt64
    public let device: Int32
    public let links: Int
    /// 0 for the folder the walk started in.
    public let depth: Int
    /// An iCloud placeholder: reading its contents would download it.
    public let isDataless: Bool

    public var name: String { FSScan.lastName(path) }
    public var url: URL { URL(fileURLWithPath: path) }
}

public enum FSWalkStep: Sendable {
    case proceed
    /// For a folder: do not go into it.
    case skipChildren
    case stop
}

/// The size of something, and what a walk of it met that is not part of it.
public struct FSSurvey: Sendable, Equatable {
    public var size = FSMeasure()
    /// The folders in it where another volume is mounted. What they hold is not counted.
    public var mounts: [String] = []

    public init() {}
}

/// Reads folders. Nothing here changes the disk, follows a symlink, or opens a file, so an
/// iCloud placeholder is never downloaded by being measured.
public enum FSScan {
    /// Visits everything below `root`, folders before what they hold. Stays on the volume
    /// `root` is on unless `crossVolumes` is set.
    public static func walk(_ root: URL, crossVolumes: Bool = false, _ visit: (FSEntry) -> FSWalkStep) {
        let path = root.path
        guard let cPath = strdup(path) else { return }
        defer { free(cPath) }
        var argv: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        var options = FTS_PHYSICAL | FTS_NOCHDIR
        if !crossVolumes { options |= FTS_XDEV }
        guard let stream = fts_open(&argv, options, nil) else { return }
        defer { fts_close(stream) }

        // What a visit leaves to be released later is released now and then during the
        // walk, not at its end: a walk can meet millions of files.
        while autoreleasepool(invoking: { visitSome(stream, visit) }) {
            if Task.isCancelled { return }
        }
    }

    /// How many entries are visited before temporary memory is given back.
    static let entriesPerPool = 1024

    /// Visits the next entries of a walk. False when the walk is over.
    private static func visitSome(_ stream: UnsafeMutablePointer<FTS>, _ visit: (FSEntry) -> FSWalkStep) -> Bool {
        for _ in 0..<entriesPerPool {
            guard let ent = fts_read(stream) else { return false }
            let info = Int32(ent.pointee.fts_info)
            let kind: FSEntry.Kind
            switch info {
            case FTS_F: kind = .file
            case FTS_D: kind = .folder
            case FTS_SL, FTS_SLNONE: kind = .symlink
            case FTS_DNR, FTS_ERR, FTS_NS: kind = .unreadable
            case FTS_DP, FTS_DC, FTS_DOT: continue
            default: kind = .other
            }
            let entryPath = String(cString: ent.pointee.fts_path)
            let depth = Int(ent.pointee.fts_level)
            let entry: FSEntry
            if kind != .unreadable, let st = ent.pointee.fts_statp?.pointee {
                entry = FSEntry(
                    path: entryPath, kind: kind,
                    bytes: Int64(st.st_blocks) * 512, logicalBytes: Int64(st.st_size),
                    modified: date(st.st_mtimespec), accessed: date(st.st_atimespec), created: date(st.st_birthtimespec),
                    inode: UInt64(st.st_ino), device: Int32(st.st_dev), links: Int(st.st_nlink), depth: depth,
                    isDataless: st.st_flags & 0x4000_0000 != 0)
            } else {
                entry = FSEntry(
                    path: entryPath, kind: .unreadable, bytes: 0, logicalBytes: 0,
                    modified: .distantPast, accessed: .distantPast, created: .distantPast,
                    inode: 0, device: 0, links: 0, depth: depth, isDataless: false)
            }
            switch visit(entry) {
            case .proceed: break
            case .skipChildren:
                if kind == .folder { fts_set(stream, ent, FTS_SKIP) }
            case .stop: return false
            }
        }
        return true
    }

    /// The size of a file, or of a folder and everything in it. A file with several hard
    /// links is counted once.
    public static func measure(_ url: URL) -> FSMeasure {
        survey(url).size
    }

    /// The size of a file or folder, and the folders in it where another volume is mounted.
    /// `volume` says which volume an entry is on; see `SystemEnvironment.volume`.
    public static func survey(_ url: URL, volume: (_ path: String, _ device: Int32) -> Int32 = { $1 }) -> FSSurvey {
        var m = FSMeasure()
        var mounts: [String] = []
        var linked = Set<UInt64>()
        var own: Int32?
        walk(url) { e in
            if e.kind == .folder {
                let on = volume(e.path, e.device)
                if e.depth == 0 {
                    own = on
                } else if on != own {
                    mounts.append(e.path)
                    return .skipChildren
                }
            }
            switch e.kind {
            case .file:
                if e.links > 1, !linked.insert(e.inode).inserted { return .proceed }
                m.bytes += e.bytes
                m.logicalBytes += e.logicalBytes
                m.files += 1
                m.newest = max(m.newest ?? e.modified, e.modified)
                m.oldest = min(m.oldest ?? e.modified, e.modified)
            case .folder:
                m.bytes += e.bytes
                if e.depth > 0 { m.folders += 1 }
            case .symlink, .other:
                m.bytes += e.bytes
            case .unreadable:
                m.unreadable += 1
            }
            return .proceed
        }
        var out = FSSurvey()
        out.size = m
        out.mounts = mounts
        return out
    }

    /// Several places measured at once.
    public static func measure(all urls: [URL]) async -> [FSMeasure] {
        await withTaskGroup(of: (Int, FSMeasure).self) { group in
            for (i, url) in urls.enumerated() {
                group.addTask { (i, measure(url)) }
            }
            var out = [FSMeasure](repeating: .zero, count: urls.count)
            for await (i, m) in group { out[i] = m }
            return out
        }
    }

    /// What a folder holds, hidden files included. Empty if it cannot be read.
    public static func children(_ url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [])) ?? []
    }

    /// The last name in a path. Works on the Swift string itself: `NSString` makes a
    /// temporary copy for every file, which adds up over a whole disk.
    public static func lastName(_ path: String) -> String {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { return path }
        let after = path.utf8.index(after: slash)
        return after == path.utf8.endIndex ? path : String(path[after...])
    }

    /// Whether something is at the path. A symlink counts even when it points nowhere.
    public static func exists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    public static func isFolder(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    public static func isSymlink(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    /// Whether a folder can be listed. Folders macOS guards (Mail, Safari) cannot be without
    /// Full Disk Access.
    public static func isReadable(_ url: URL) -> Bool {
        guard let dir = opendir(url.path) else { return false }
        closedir(dir)
        return true
    }

    private static func date(_ ts: timespec) -> Date {
        Date(timeIntervalSince1970: Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000)
    }
}
