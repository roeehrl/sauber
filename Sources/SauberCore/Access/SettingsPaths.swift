import Foundation

/// The lists of paths the user keeps in Settings: the folders searched for projects and the
/// paths every scan skips. Paths are stored the way Sauber shows them ("~/Projects",
/// "/Volumes/Work"), which is the form `SystemEnvironment.expand` reads back.
public enum SettingsPaths {
    public enum Purpose: Sendable {
        /// Folders the Developer section searches for projects.
        case projectFolders
        /// Paths a scan does not look inside.
        case exclusions
    }

    /// A list after something was added, and what was left out and why.
    public struct Change: Sendable, Equatable {
        public var paths: [String]
        /// One plain sentence per path that was not added.
        public var notes: [String]

        public init(paths: [String], notes: [String] = []) {
            self.paths = paths
            self.notes = notes
        }
    }

    /// The form a picked file or folder is stored in.
    public static func stored(_ url: URL, env: SystemEnvironment) -> String {
        env.display(url.standardizedFileURL)
    }

    /// Whether `inner` is `outer` itself or lies inside it.
    public static func covers(_ outer: URL, _ inner: URL) -> Bool {
        let o = outer.standardizedFileURL.path
        let i = inner.standardizedFileURL.path
        if o == i { return true }
        return i.hasPrefix(o == "/" ? "/" : o + "/")
    }

    /// Adds picked paths to a list. A path the list already covers is left out; a path that
    /// covers entries of the list replaces them. Paths that make no sense for the purpose
    /// are refused, with the reason in `notes`.
    public static func adding(_ urls: [URL], to list: [String], purpose: Purpose, env: SystemEnvironment) -> Change {
        var paths = list
        var notes: [String] = []
        for picked in urls {
            let url = picked.standardizedFileURL
            let shown = env.display(url)
            if let reason = refusal(url, shown: shown, purpose: purpose, env: env) {
                notes.append(reason)
                continue
            }
            if let holder = paths.first(where: { covers(env.expand($0), url) }) {
                if env.expand(holder).standardizedFileURL.path != url.path {
                    notes.append("\(shown) is already inside \(holder).")
                }
                continue
            }
            paths.removeAll { covers(url, env.expand($0)) }
            paths.append(shown)
        }
        return Change(paths: paths, notes: notes)
    }

    /// The list without one entry.
    public static func removing(_ path: String, from list: [String]) -> [String] {
        list.filter { $0 != path }
    }

    /// Why a path cannot go on a list, or nil when it can.
    static func refusal(_ url: URL, shown: String, purpose: Purpose, env: SystemEnvironment) -> String? {
        let isRoot = url.path == env.root.path
        switch purpose {
        case .exclusions:
            if isRoot { return "The whole disk cannot be excluded: nothing would be left to scan." }
            if url.path == env.home.path { return "Your home folder cannot be excluded: nothing would be left to scan." }
            if !FSScan.exists(url) { return "\(shown) is not there any more." }
            return nil
        case .projectFolders:
            if isRoot { return "The whole disk is too much to search for projects. Pick a folder." }
            if FSScan.isSymlink(url) { return "\(shown) is a link, and a scan does not follow links." }
            if !FSScan.isFolder(url) { return "\(shown) is not a folder." }
            return nil
        }
    }
}
