import Foundation

/// Looks inside a folder that is meant to hold only what rebuilds itself, for things that
/// do not: a checkout of a repository, or a browser profile somebody signed in with. Reads
/// only names, never a file.
enum FolderContents {
    /// What version control keeps at the top of a checkout. In a git worktree it is a file.
    private static let repositoryNames: Set<String> = [".git", ".hg", ".svn", ".jj"]

    /// The files a Chromium, Firefox or WebKit profile keeps sign-ins in. A browser's own
    /// cache folder has none of them.
    private static let profileFiles: Set<String> = [
        "Login Data", "Cookies", "Local State", "logins.json", "key4.db", "cookies.sqlite",
        "Cookies.binarycookies",
    ]

    /// Whether a checkout of a repository is in the folder, at most `depth` levels down.
    /// `skipping` names places below the folder that are not looked at ("checkouts").
    static func holdsRepository(_ url: URL, depth: Int = 4, skipping: Set<String> = []) -> Bool {
        let top = url.path.count + 1
        return contains(url, depth: depth) { entry in
            if repositoryNames.contains(entry.name) { return .found }
            return !skipping.isEmpty && skipping.contains(String(entry.path.dropFirst(top))) ? .skip : .goOn
        }
    }

    /// Whether a browser profile is in the folder. Tools that drive a browser keep one below
    /// `~/Library/Caches`, with the cookies and sign-ins of the sites it was used on. `url` can
    /// also be one of a profile's files itself.
    static func holdsBrowserProfile(_ url: URL) -> Bool {
        contains(url, depth: 8, itself: true) { $0.kind == .file && profileFiles.contains($0.name) ? .found : .goOn }
    }

    private enum Look { case found, skip, goOn }

    private static func contains(_ url: URL, depth: Int, itself: Bool = false, _ look: (FSEntry) -> Look) -> Bool {
        var found = false
        FSScan.walk(url) { entry in
            guard itself || entry.depth > 0 else { return .proceed }
            switch look(entry) {
            case .found:
                found = true
                return .stop
            case .skip:
                return .skipChildren
            case .goOn:
                return entry.kind == .folder && entry.depth >= depth ? .skipChildren : .proceed
            }
        }
        return found
    }
}
