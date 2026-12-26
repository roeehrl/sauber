import Darwin
import Foundation

/// The lists of paths the user keeps in Settings: the folders searched for projects and the
/// paths every scan skips. Paths are stored the way Sauber shows them ("~/Projects",
/// "/Volumes/Work"), which is the form `SystemEnvironment.expand` reads back.
///
/// A scan never follows a link, so it meets everything at the place it really is. A picked
/// path can lead through a link all the same ("~/Projects" that points at another disk,
/// "/Volumes/Macintosh HD/Users/…"). The lists therefore hold the real place: a project
/// folder is stored as the folder it really is, and an exclusion is listed both as picked
/// and as the place it leads to, so a scan skips it whichever way it comes across it.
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
        /// One plain sentence per path that was not added, or that was added in another
        /// form than it was picked in.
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

    /// Where a path really is: every link on the way followed, the last part included, and
    /// names spelled as the disk has them. Where the end of the path is not there, the part
    /// that is there is followed and the rest is kept as given. Reads the names on the way
    /// only; nothing is opened.
    public static func real(_ url: URL, env: SystemEnvironment) -> URL {
        let given = url.standardizedFileURL
        var there = given
        var missing: [String] = []
        var found = realPath(there.path)
        while found == nil, there.pathComponents.count > 1 {
            missing.insert(there.lastPathComponent, at: 0)
            there = there.deletingLastPathComponent()
            found = realPath(there.path)
        }
        guard var resolved = found else { return given }
        if !missing.isEmpty {
            resolved = (resolved == "/" ? "" : resolved) + "/" + missing.joined(separator: "/")
        }
        // A home folder that is itself reached through a link keeps the spelling the
        // environment uses, so the result still reads "~/…" and matches what a scan sees.
        for base in [env.home, env.root] {
            guard let realBase = realPath(base.path) else { continue }
            if resolved == realBase { return base }
            if realBase != "/", resolved.hasPrefix(realBase + "/") {
                return base.appendingPathComponent(String(resolved.dropFirst(realBase.count + 1))).standardizedFileURL
            }
        }
        return URL(fileURLWithPath: resolved).standardizedFileURL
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
            let place = real(url, env: env)
            let shown = env.display(url)
            if let reason = refusal(url, place: place, shown: shown, purpose: purpose, env: env) {
                notes.append(reason)
                continue
            }
            let throughLink = place.path != url.path
            // A project folder is searched where it really is. An exclusion is listed both
            // ways, so it holds whichever way a scan reaches it.
            let entries: [URL] = switch purpose {
            case .projectFolders: [place]
            case .exclusions: throughLink ? [url, place] : [url]
            }
            var added = false
            for entry in entries {
                let name = env.display(entry)
                if let holder = paths.first(where: { covers(env.expand($0), entry) }) {
                    if env.expand(holder).standardizedFileURL.path != entry.path {
                        notes.append(L("\(name) is already inside \(holder)."))
                    }
                    continue
                }
                paths.removeAll { covers(entry, env.expand($0)) }
                paths.append(name)
                added = true
            }
            if added, throughLink {
                switch purpose {
                case .projectFolders:
                    notes.append(L("\(shown) is really at \(env.display(place)), which is what a scan searches."))
                case .exclusions:
                    notes.append(L("\(shown) is really at \(env.display(place)). Both are listed, so a scan skips it either way."))
                }
            }
        }
        return Change(paths: paths, notes: notes)
    }

    /// The list without one entry.
    public static func removing(_ path: String, from list: [String]) -> [String] {
        list.filter { $0 != path }
    }

    /// Whether removing `url` would reach something the user excluded: `url` is excluded,
    /// lies inside an excluded folder, or holds an excluded path. Links are followed and
    /// letter case is ignored, so the answer errs towards "yes".
    ///
    /// For the code that builds rows and the code that removes them: a folder that holds
    /// an excluded path must not be removed whole.
    public static func touchesExclusion(_ url: URL, exclusions: [String], env: SystemEnvironment) -> Bool {
        guard !exclusions.isEmpty else { return false }
        let targets = spellings(url, env: env)
        for exclusion in exclusions {
            for excluded in spellings(env.expand(exclusion), env: env) {
                for target in targets where within(excluded, target) || within(target, excluded) {
                    return true
                }
            }
        }
        return false
    }

    /// Why a path cannot go on a list, or nil when it can. `place` is where `url` really is.
    static func refusal(_ url: URL, place: URL, shown: String, purpose: Purpose, env: SystemEnvironment) -> String? {
        let isRoot = url.path == env.root.path || place.path == env.root.path
        switch purpose {
        case .exclusions:
            if isRoot { return L("The whole disk cannot be excluded: nothing would be left to scan.") }
            if covers(url, env.home) || covers(place, env.home) {
                return url.path == env.home.path
                    ? L("Your home folder cannot be excluded: nothing would be left to scan.")
                    : L("\(shown) holds your home folder and cannot be excluded: nothing would be left to scan.")
            }
            if !FSScan.exists(url) { return L("\(shown) is not there any more.") }
            return nil
        case .projectFolders:
            if isRoot { return L("The whole disk is too much to search for projects. Pick a folder.") }
            if !FSScan.isFolder(place) { return L("\(shown) is not a folder.") }
            return nil
        }
    }

    // MARK: - Paths as text

    /// `realpath`: the path with every link followed, or nil when nothing is there.
    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return withoutDataVolume(String(cString: resolved))
    }

    /// The startup disk is two volumes shown as one, so "/System/Volumes/Data/Users/you" is
    /// the same folder as "/Users/you". Not a link, so `realpath` keeps the long form, which
    /// no scan ever meets. Returns the short one where both are the same thing on the disk.
    private static func withoutDataVolume(_ path: String) -> String {
        let data = "/System/Volumes/Data"
        if path == data { return "/" }
        guard path.hasPrefix(data + "/") else { return path }
        let short = String(path.dropFirst(data.count))
        var long = stat(), other = stat()
        guard lstat(path, &long) == 0, lstat(short, &other) == 0,
              long.st_dev == other.st_dev, long.st_ino == other.st_ino
        else { return path }
        return short
    }

    /// A path as given and as it really is, in lower case.
    private static func spellings(_ url: URL, env: SystemEnvironment) -> Set<String> {
        [url.standardizedFileURL.path.lowercased(), real(url, env: env).path.lowercased()]
    }

    /// Whether the path `inner` is `outer` or lies below it.
    private static func within(_ outer: String, _ inner: String) -> Bool {
        inner == outer || inner.hasPrefix(outer == "/" ? "/" : outer + "/")
    }
}
