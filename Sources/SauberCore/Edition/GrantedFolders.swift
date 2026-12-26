import Foundation
import Synchronization

/// The folders the person let Sauber into, for the edition that runs in the App Sandbox.
/// There a program sees its own data and what was chosen in an open panel. A bookmark of
/// each choice is kept, so the question is asked once and not at every start.
public final class GrantedFolders: Sendable {
    private struct Entry: Codable {
        var path: String
        var bookmark: Data
    }

    private struct State {
        /// Folders that are open now, by path.
        var open: [String: URL] = [:]
    }

    private let file: URL?
    private let state = Mutex(State())
    /// Makes and reads bookmarks. Tests put plain ones here: a scoped one needs the sandbox.
    private let scoped: Bool

    /// - file: where the bookmarks are kept; nil keeps them in memory only.
    public init(file: URL?, scoped: Bool = true) {
        self.file = file
        self.scoped = scoped
    }

    /// The folders that are open now.
    public var folders: [URL] { state.withLock { $0.open.keys.sorted().map { URL(fileURLWithPath: $0, isDirectory: true) } } }

    /// Whether this path is inside a folder that is open.
    public func covers(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return state.withLock { $0.open.keys.contains { path == $0 || path.hasPrefix($0 == "/" ? "/" : $0 + "/") } }
    }

    /// Opens what was chosen at earlier starts. A folder that was moved or deleted since is
    /// forgotten. Returns the folders that are open afterwards.
    @discardableResult
    public func restore() -> [URL] {
        var kept: [Entry] = []
        for entry in stored() {
            var isStale = false
            guard let url = try? URL(
                resolvingBookmarkData: entry.bookmark, options: scoped ? [.withSecurityScope] : [], relativeTo: nil,
                bookmarkDataIsStale: &isStale), open(url, as: entry.path)
            else { continue }
            // A stale bookmark still works once: make a new one while the folder is open.
            kept.append(isStale ? (try? self.entry(for: url, path: entry.path)) ?? entry : entry)
        }
        save(kept)
        return folders
    }

    /// Takes a folder the person just chose in an open panel and remembers it.
    public func grant(_ url: URL) throws {
        let url = url.standardizedFileURL
        guard open(url, as: url.path) else { throw CocoaError(.fileReadNoPermission) }
        var all = stored().filter { $0.path != url.path }
        all.append(try entry(for: url, path: url.path))
        save(all)
    }

    /// Forgets a folder and closes it.
    public func revoke(_ url: URL) {
        let path = url.standardizedFileURL.path
        if let was = state.withLock({ $0.open.removeValue(forKey: path) }), scoped { was.stopAccessingSecurityScopedResource() }
        save(stored().filter { $0.path != path })
    }

    /// Opens a folder under the path it was chosen by: a bookmark may come back spelled
    /// another way ("/private/var" for "/var").
    private func open(_ url: URL, as path: String) -> Bool {
        if state.withLock({ $0.open[path] != nil }) { return true }
        guard !scoped || url.startAccessingSecurityScopedResource() else { return false }
        state.withLock { $0.open[path] = url }
        return true
    }

    private func entry(for url: URL, path: String) throws -> Entry {
        Entry(path: path, bookmark: try url.bookmarkData(
            options: scoped ? [.withSecurityScope] : [], includingResourceValuesForKeys: nil, relativeTo: nil))
    }

    private func stored() -> [Entry] {
        guard let file, let data = try? Data(contentsOf: file) else { return memory.withLock { $0 } }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    private let memory = Mutex<[Entry]>([])

    private func save(_ entries: [Entry]) {
        guard let file else {
            memory.withLock { $0 = entries }
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: file, options: .atomic)
    }
}
