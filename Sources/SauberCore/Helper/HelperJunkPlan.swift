import Foundation

/// One system cache or one group of old system logs, with its size.
public struct HelperJunkItem: Sendable, Equatable {
    public enum Kind: String, Sendable { case cache, logs }

    public var kind: Kind
    /// The cache folder, or the log folder the old files are in.
    public var path: String
    public var bytes: Int64
    public var files: Int

    public init(kind: Kind, path: String, bytes: Int64, files: Int) {
        self.kind = kind
        self.path = path
        self.bytes = bytes
        self.files = files
    }
}

/// The system caches and logs the helper clears. The list is fixed here: the app cannot
/// name a path, it can only ask for this list to be measured or cleared.
///
/// - Caches: what is directly inside /Library/Caches, except a few that are not plain caches.
///   A cache folder is emptied and stays, so whoever owns it finds it where it was, with
///   the owner and permissions it had. A loose file is removed.
/// - Logs: log files in /Library/Logs and /private/var/log that have not changed for a
///   week. Folders stay; so does any file that is not named like a log.
///
/// Links are never followed and never removed.
public struct HelperJunkPlan: Sendable {
    public static let cacheFolder = "/Library/Caches"
    public static let logFolders = ["/Library/Logs", "/private/var/log"]
    public static let minimumLogAge: TimeInterval = 7 * 86_400
    /// How far below a log folder old files are looked for.
    public static let maximumLogDepth = 8

    /// Left in /Library/Caches: the icon store (icons go blank until the next restart), the
    /// login window's copy of the desktop picture, and colour profiles.
    public static let keptCaches: Set<String> = ["com.apple.iconservices.store", "Desktop Pictures", "ColorSync"]

    /// "/" in the helper. In tests, a folder that stands in for it.
    public var root: URL
    public var now: Date

    public init(root: URL = URL(fileURLWithPath: "/"), now: Date = Date()) {
        self.root = root
        self.now = now
    }

    public struct Result: Sendable, Equatable {
        public var items: [HelperJunkItem] = []
        public var failures: [String] = []

        public var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
        public var files: Int { items.reduce(0) { $0 + $1.files } }

        /// One line per item, "bytes<tab>path", for the reply to the app.
        public var lines: String {
            items.map { "\($0.bytes)\t\($0.path)" }.joined(separator: "\n")
        }
    }

    /// What clearing would remove. Changes nothing.
    public func measure() -> Result {
        visit(remove: false)
    }

    /// Clears the list and reports what went.
    public func clean() -> Result {
        visit(remove: true)
    }

    // MARK: - Rules

    /// Whether something directly inside /Library/Caches stays.
    public static func isKeptCache(_ name: String) -> Bool {
        name.hasPrefix(".") || keptCaches.contains(name) || name.lowercased().hasSuffix("datavault")
            || HelperValidator.isOwn(name)
    }

    /// Whether a file is named like a log: "system.log", "keybagd.log.0", "install.log.2.gz",
    /// "wifi-12-25.asl", "Crash_2026-12-01.ips". A file with no such part in its name is
    /// not one Sauber understands, so it stays.
    public static func looksLikeLog(_ name: String) -> Bool {
        let parts = name.lowercased().split(separator: ".").dropFirst()
        return parts.contains { logSuffixes.contains(String($0)) }
    }

    private static let logSuffixes: Set<String> = [
        "log", "gz", "bz2", "xz", "asl", "out", "err", "old", "crash", "ips", "diag", "panic", "spin", "hang",
        "tracev3", "core_analytics",
    ]

    // MARK: - The walk

    private func visit(remove: Bool) -> Result {
        var result = Result()

        if let caches = SecureFolder.open(Self.cacheFolder, below: root) {
            for name in caches.names() where !Self.isKeptCache(name) {
                // Only real files and folders. A link stays where it is.
                guard let st = caches.status(of: name), SecureFolder.isFolder(st) || SecureFolder.isFile(st) else { continue }
                let tally: SecureTally
                if SecureFolder.isFolder(st) {
                    tally = remove ? caches.removeContents(of: name) : caches.measureContents(of: name)
                } else {
                    tally = remove ? caches.remove(name) : caches.measure(name)
                }
                result.failures += tally.failures
                if tally.bytes > 0 || tally.items > 0 {
                    result.items.append(HelperJunkItem(
                        kind: .cache, path: Self.cacheFolder + "/" + name, bytes: tally.bytes, files: tally.items))
                }
            }
        }

        let cutoff = now.addingTimeInterval(-Self.minimumLogAge)
        for path in Self.logFolders {
            guard let folder = SecureFolder.open(path, below: root) else { continue }
            var tally = SecureTally()
            oldLogs(in: folder, cutoff: cutoff, depth: 0, remove: remove, into: &tally)
            result.failures += tally.failures
            if tally.items > 0 {
                result.items.append(HelperJunkItem(kind: .logs, path: path, bytes: tally.bytes, files: tally.items))
            }
        }
        result.failures = Array(result.failures.prefix(20))
        return result
    }

    private func oldLogs(in folder: SecureFolder, cutoff: Date, depth: Int, remove: Bool, into tally: inout SecureTally) {
        for name in folder.names() {
            guard let st = folder.status(of: name) else { continue }
            if SecureFolder.isFolder(st) {
                guard depth < Self.maximumLogDepth, let sub = folder.subfolder(name) else { continue }
                oldLogs(in: sub, cutoff: cutoff, depth: depth + 1, remove: remove, into: &tally)
            } else if SecureFolder.isFile(st), Self.looksLikeLog(name) {
                let modified = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec))
                guard modified < cutoff else { continue }
                if remove {
                    // Logs are rotated: by now the name may belong to a newer file.
                    tally.add(folder.removeFile(name, seen: st))
                } else {
                    tally.bytes += Int64(st.st_blocks) * 512
                    tally.items += 1
                }
            }
        }
    }
}
