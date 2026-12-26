import Foundation

/// Tells whether a file is part of something that needs it where it is: a code project, or a
/// media library an app manages. Two projects often hold the same picture or library on
/// purpose, and Music loses a song whose file is moved. Such copies are listed, but Sauber
/// never ticks them for the user.
struct ManagedPlaces {
    private let env: SystemEnvironment
    private let home: String
    /// What was found out about each folder, so a folder is listed once.
    private var known: [String: String?] = [:]

    init(env: SystemEnvironment) {
        self.env = env
        self.home = env.home.path
    }

    static let project = L("a code project")

    /// Folders below home whose files belong to an app, lower case, by their path from home.
    static let libraries: [String: String] = [
        "music/music": L("the Music library"),
        "music/itunes": L("the iTunes library"),
        "music/audio music apps": L("the Logic and GarageBand library"),
        "movies/tv": L("the TV library"),
        "calibre library": L("the Calibre library"),
        "zotero": L("the Zotero library"),
    ]

    /// Names that mark a folder as the top of a code project.
    static let projectMarkers: Set<String> = [
        ".git", ".hg", ".svn", ".jj", "Package.swift", "package.json", "Cargo.toml", "go.mod", "pom.xml",
        "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "pyproject.toml", "setup.py",
        "CMakeLists.txt", "Gemfile", "composer.json", "pubspec.yaml", "mix.exs", "ProjectSettings",
    ]
    static let projectExtensions: Set<String> = ["xcodeproj", "xcworkspace", "sln", "uproject"]

    /// What the file is part of, as it reads in a sentence: L("a code project"). Nil for a file
    /// that stands on its own.
    mutating func owner(ofFile path: String) -> String? {
        owner(ofFolder: (path as NSString).deletingLastPathComponent)
    }

    private mutating func owner(ofFolder folder: String) -> String? {
        // The home folder itself does not count: some people keep their dot files in git.
        guard folder.hasPrefix(home + "/") else { return nil }
        if let answer = known[folder] { return answer }
        let relative = String(folder.dropFirst(home.count + 1)).lowercased()
        let answer = Self.libraries[relative] ?? owner(ofFolder: (folder as NSString).deletingLastPathComponent)
            ?? (Self.isProject(folder) ? Self.project : nil)
        known[folder] = .some(answer)
        return answer
    }

    private static func isProject(_ folder: String) -> Bool {
        FSScan.children(URL(fileURLWithPath: folder)).contains {
            projectMarkers.contains($0.lastPathComponent) || projectExtensions.contains($0.pathExtension.lowercased())
        }
    }
}
