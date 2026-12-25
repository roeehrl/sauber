import Foundation
import UniformTypeIdentifiers

/// Walks the user's own files for Large & Old Files and Duplicates.
///
/// It visits plain files only and stays out of everything that is not the user's to sort
/// through by hand: `~/Library`, hidden folders (the Trash among them), packages such as
/// apps and photo libraries, build folders, the places `PathSafety` protects, and the
/// folders excluded in Settings. iCloud placeholders are passed over, so nothing is ever
/// downloaded by being looked at.
struct FileWalker: Sendable {
    let env: SystemEnvironment
    private let home: String
    private let excluded: [String]

    init(context: AppContext) {
        self.init(env: context.env, exclusions: context.settings.value.exclusions)
    }

    init(env: SystemEnvironment, exclusions: [String]) {
        self.env = env
        self.home = env.home.path
        self.excluded = exclusions
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { env.expand($0).standardizedFileURL.path.lowercased() }
    }

    /// Calls `visit` for every file below the home folder that the sections may look at.
    /// `enteringFolder` is told the folders near the top as the walk reaches them, for the
    /// progress line. Returns the folders that could not be read, as they are displayed.
    func walk(enteringFolder: (String) -> Void = { _ in }, _ visit: (FSEntry) -> Void) -> [String] {
        var unreadable: [String] = []
        var packageByExtension: [String: Bool] = [:]

        FSScan.walk(env.home) { entry in
            switch entry.kind {
            case .folder:
                guard entry.depth > 0 else { return .proceed }
                // A folder whose listing is still in iCloud: opening it would fetch it.
                if entry.isDataless { return .skipChildren }
                if skips(folder: entry, packageByExtension: &packageByExtension) { return .skipChildren }
                if entry.depth <= 2 { enteringFolder(env.display(entry.url)) }
                return .proceed
            case .file:
                let name = entry.name
                if name.hasPrefix(".") || entry.isDataless || isExcluded(entry.path) { return .proceed }
                visit(entry)
                return .proceed
            case .unreadable:
                if unreadable.count < 50 { unreadable.append(env.display(entry.url)) }
                return .proceed
            case .symlink, .other:
                return .proceed
            }
        }
        return unreadable
    }

    // MARK: - What is skipped

    /// Whether the walk stays out of a folder.
    func skips(folder entry: FSEntry, packageByExtension: inout [String: Bool]) -> Bool {
        let name = entry.name
        if name.hasPrefix(".") { return true }
        let relative = relativeToHome(entry.path)
        if relative == "Library" { return true }
        if isProtected(relative) || BuildFolders.isToolFolder(relativeToHome: relative) { return true }
        if isExcluded(entry.path) { return true }

        let ext = (name as NSString).pathExtension.lowercased()
        if !ext.isEmpty {
            if PathSafety.protectedExtensions.contains(ext) { return true }
            if let known = packageByExtension[ext] {
                if known { return true }
            } else {
                let isPackage = Self.isPackage(extension: ext)
                packageByExtension[ext] = isPackage
                if isPackage { return true }
            }
            // A package whose app is not installed, or a plug-in of a type macOS does not know.
            if BuildFolders.exists(entry.path + "/Contents/Info.plist") { return true }
        }
        return BuildFolders.isBuildFolder(name: name, path: entry.path)
    }

    /// Whether the user excluded a path in Settings. Case is ignored, as Mac disks do and as
    /// the engine does when it refuses to remove such a path.
    func isExcluded(_ path: String) -> Bool {
        guard !excluded.isEmpty else { return false }
        let path = path.lowercased()
        return excluded.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// The path below the home folder, without a leading slash.
    private func relativeToHome(_ path: String) -> String {
        guard path.hasPrefix(home + "/") else { return path }
        return String(path.dropFirst(home.count + 1))
    }

    private func isProtected(_ relative: String) -> Bool {
        PathSafety.protectedHomePaths.contains { relative == $0 || relative.hasPrefix($0 + "/") }
    }

    /// Folders that Finder shows as one file. The fixed list covers types whose app may not
    /// be installed; the system's type table covers the rest.
    static func isPackage(extension ext: String) -> Bool {
        if knownPackageExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .package) || type.conforms(to: .bundle)
    }

    static let knownPackageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "kext", "appex", "xpc", "component", "saver", "prefpane",
        "qlgenerator", "mdimporter", "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary",
        "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "theater", "logicx", "band", "garageband",
        "xcodeproj", "xcworkspace", "xcarchive", "dsym", "playground", "xcassets", "lproj", "rtfd", "download",
        "scriv", "sparsebundle", "pvm", "vmwarevm", "utm", "parallels", "lrlibrary", "lrdata", "dvdmedia",
        "pages", "numbers", "key", "docset", "wdgt", "screenflow", "tmbundle",
    ]
}

/// Tells folders that a build tool or package manager fills. Their contents are not the
/// user's own files: the Developer section looks after them, and two identical files inside
/// one are there on purpose.
enum BuildFolders {
    /// Names that only ever mean tool output.
    static let always: Set<String> = [
        "node_modules", "bower_components", "DerivedData", "Pods", "Carthage", "__pycache__", "site-packages",
        "xcuserdata",
    ]

    /// Names that mean tool output only beside a project file.
    static let besideProject: [String: [String]] = [
        "build": ["build.gradle", "build.gradle.kts", "settings.gradle", "CMakeLists.txt", "Makefile", "package.json",
                  "Package.swift", "pubspec.yaml", "setup.py", "pyproject.toml", "meson.build", "build.xml"],
        "dist": ["package.json", "pyproject.toml", "setup.py"],
        "out": ["package.json", "build.gradle", "build.gradle.kts"],
        "target": ["Cargo.toml", "pom.xml", "build.sbt", "project.clj"],
        "vendor": ["go.mod", "Gemfile", "composer.json"],
        "_build": ["mix.exs", "conf.py", "dune-project", "Makefile"],
    ]

    /// Names a Python environment is usually given. It counts only with its marker inside.
    static let environmentNames: Set<String> = ["venv", "env", "virtualenv"]

    /// Folders below home that hold a tool's downloads, by their path from home.
    static let homeRelative: Set<String> = ["go/pkg", "miniconda3", "anaconda3", "miniforge3", "mambaforge"]

    static func isBuildFolder(name: String, path: String) -> Bool {
        if always.contains(name) || name.hasPrefix("cmake-build-") { return true }
        if let markers = besideProject[name] {
            let parent = (path as NSString).deletingLastPathComponent
            return markers.contains { exists(parent + "/" + $0) }
        }
        if environmentNames.contains(name) {
            return exists(path + "/pyvenv.cfg") || exists(path + "/conda-meta")
        }
        return false
    }

    static func isToolFolder(relativeToHome relative: String) -> Bool {
        homeRelative.contains(relative)
    }

    static func exists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }
}
