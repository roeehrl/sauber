import Foundation

/// Finds big files that have not been opened for a long time. Reads only.
///
/// "Last opened" is Spotlight's last-used date, which Finder and apps' Open panels keep,
/// or the file's access time when that is later or Spotlight has nothing. The later of the
/// two is taken because each misses things: a tool that reads a file leaves no mark in
/// Spotlight, and where Spotlight has no record of its own it answers with an older date
/// from the file itself. Two more dates keep a file off the list, because either one shows
/// it was in use inside the window: the time it last changed, and the time it arrived in
/// its folder (a copy carries its original's dates, so without this a file copied here
/// yesterday would look years old).
public struct LargeFilesScanner: Sendable {
    /// Where the dates the folder walk does not give come from. Tests put their own in.
    public struct Signals: Sendable {
        /// Spotlight's last-used date.
        public var lastUsed: @Sendable (URL) -> Date?
        /// When the file arrived in its folder.
        public var added: @Sendable (String) -> Date?

        public init(lastUsed: @escaping @Sendable (URL) -> Date?, added: @escaping @Sendable (String) -> Date?) {
            self.lastUsed = lastUsed
            self.added = added
        }

        /// What macOS knows.
        public static let system = Signals(lastUsed: FileFacts.lastUsedDate, added: FileFacts.dateAdded)
    }

    public let context: AppContext
    private let signals: Signals

    public init(context: AppContext) {
        self.init(context: context, signals: .system)
    }

    public init(context: AppContext, signals: Signals) {
        self.context = context
        self.signals = signals
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> LargeFilesReport {
        if context.isDemo { return .demo() }

        let settings = context.settings.value
        let minimumBytes = max(settings.largeFileMinimumBytes, 1)
        let minimumDays = max(settings.oldFileMinimumDays, 0)
        let cutoff = context.env.now().addingTimeInterval(-Double(minimumDays) * 86_400)
        let env = context.env
        let safety = PathSafety(env: env)
        var files: [LargeFile] = []
        // Files with several names (hard links) are listed under the first one met.
        var linked = Set<UInt64>()

        progress(L("Looking for large files"))
        let unreadable = FileWalker(context: context).walk(enteringFolder: { progress(L("Looking in \($0)")) }) { entry in
            // The cheap checks first: most files are small, and most big ones are in use.
            guard entry.bytes >= minimumBytes, entry.modified <= cutoff else { return }
            let url = entry.url
            let lastOpened = max(signals.lastUsed(url) ?? .distantPast, entry.accessed)
            guard lastOpened <= cutoff else { return }
            if let added = signals.added(entry.path), added > cutoff { return }
            // Anything the engine would refuse to move is not offered in the first place.
            guard safety.isSafe(url, method: .trash) else { return }
            if entry.links > 1, !linked.insert(entry.inode).inserted { return }
            files.append(LargeFile(
                path: entry.path, name: entry.name, folder: env.display(url.deletingLastPathComponent()),
                kind: .of(entry.name), bytes: entry.bytes, created: entry.created, modified: entry.modified,
                lastOpened: lastOpened, downloadedFrom: FileFacts.downloadHost(entry.path)))
        }
        return .found(files, minimumBytes: minimumBytes, minimumDays: minimumDays, unreadable: unreadable)
    }
}
