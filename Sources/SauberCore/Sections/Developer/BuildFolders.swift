import Darwin
import Foundation

/// The four rows of the Build folders panel.
enum BuildFolderKind: String, Sendable, CaseIterable {
    /// `target` beside Cargo.toml or pom.xml.
    case target
    case nodeModules
    /// Build output under other names: build, dist, .next, .nuxt, .build, .gradle.
    case output
    /// Python virtual environments.
    case venv
}

/// A folder a build or an install made, found beside the file that marks its project.
struct BuildFolder: Sendable, Equatable {
    var url: URL
    var kind: BuildFolderKind
    /// "Rust", "Node", "Gradle": what made it.
    var language: String
    /// The newest change anywhere in the project it belongs to, build folders aside.
    var projectModified: Date?
    /// The top folder of that project.
    var project: URL?
}

/// The lines of one `.gitignore`, enough of them understood to answer one question: does
/// it list this folder? Anything it cannot read for certain counts as "no".
struct GitIgnore: Sendable {
    struct Line: Sendable {
        var pattern: String
        var negated: Bool
        /// The pattern names a path from the file's own folder, not just a name.
        var anchored: Bool
    }

    /// The folder the file is in.
    let base: String
    let lines: [Line]

    init(base: String, text: String) {
        self.base = base
        var lines: [Line] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var p = raw.trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty, !p.hasPrefix("#") else { continue }
            let negated = p.hasPrefix("!")
            if negated { p.removeFirst() }
            for suffix in ["/**", "/*", "/"] where p.hasSuffix(suffix) && p.count > suffix.count {
                p.removeLast(suffix.count)
                break
            }
            var anchored = p.contains("/")
            if p.hasPrefix("/") { p.removeFirst() }
            if p.hasPrefix("**/") {
                p.removeFirst(3)
                anchored = p.contains("/")
            }
            guard !p.isEmpty else { continue }
            lines.append(Line(pattern: p, negated: negated, anchored: anchored))
        }
        self.lines = lines
    }

    /// Reads a `.gitignore`. Nil when there is none or it is unreasonably big.
    init?(folder: String) {
        let file = folder + "/.gitignore"
        var st = stat()
        guard lstat(file, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size <= 512_000, !st.isInCloudOnly,
              let text = try? String(contentsOfFile: file, encoding: .utf8)
        else { return nil }
        self.init(base: folder, text: text)
    }

    /// True when the file ignores the folder, false when it brings it (or something in it)
    /// back with a "!" line, nil when it says nothing about it.
    func verdict(forFolder path: String) -> Bool? {
        guard path.hasPrefix(base + "/") else { return nil }
        let rel = String(path.dropFirst(base.count + 1))
        let name = (rel as NSString).lastPathComponent
        var verdict: Bool?
        for line in lines {
            if line.negated, line.pattern.hasPrefix(rel + "/") || line.pattern.hasPrefix(name + "/") {
                // Something inside the folder is kept under version control.
                verdict = false
                continue
            }
            let matches = line.anchored
                ? fnmatch(line.pattern, rel, FNM_PATHNAME) == 0
                : fnmatch(line.pattern, name, 0) == 0
            if matches { verdict = !line.negated }
        }
        return verdict
    }
}

private extension stat {
    /// An iCloud placeholder: reading the file or listing the folder would download it.
    var isInCloudOnly: Bool { st_flags & 0x4000_0000 != 0 }
}

/// Walks project folders and finds the build folders in them. Reads only.
///
/// A folder counts as build output when it sits beside the file that marks a project and
/// there is proof that a tool made it: its name is one only a tool uses (`node_modules`,
/// `.next`), it holds what the tool always writes (`CACHEDIR.TAG`, `pyvenv.cfg`,
/// `CMakeCache.txt`), or the project's `.gitignore` lists it. A plain `build` or `dist`
/// with no such proof may be source, and is left alone.
struct BuildFolderFinder: Sendable {
    let env: SystemEnvironment
    /// Folders the user excluded. Nothing at or below one is looked at, and a build folder
    /// with one inside is left out.
    let exclusions: DeveloperExclusions
    var maxDepth = 24

    init(env: SystemEnvironment, exclusions: [URL] = []) {
        self.env = env
        self.exclusions = DeveloperExclusions(exclusions)
    }

    struct Result: Sendable {
        var folders: [BuildFolder] = []
        /// Folders near the top that could not be listed.
        var unreadable: [URL] = []
        /// How many files and folders the walk looked at.
        var examined = 0
    }

    /// Folders of the home folder that hold no projects, or that other sections look at.
    static let homeSkips: Set<String> = ["Library", "Applications", "Music", "Movies", "Pictures", "Public"]

    /// Folders never entered while looking for projects: version control, editors' and
    /// tools' own caches, and the build folders themselves.
    static let skippedNames: Set<String> = [
        "node_modules", "Pods", "DerivedData", "bower_components", "__pycache__", "site-packages",
        ".git", ".hg", ".svn", ".jj", ".Trash", ".Trashes", ".cache", ".idea", ".vscode", ".vs", ".tox", ".nox",
        ".mypy_cache", ".pytest_cache", ".ruff_cache", ".dart_tool", ".swiftpm", ".bundle", ".terraform",
        ".yarn", ".pnpm-store", ".npm", ".cargo", ".rustup", ".gradle", ".m2", ".venv", ".next", ".nuxt",
        ".build", ".turbo", ".parcel-cache", ".svelte-kit", ".angular", ".expo", ".direnv", ".devenv",
        ".stack-work", ".ipynb_checkpoints", ".Spotlight-V100", ".fseventsd", ".DocumentRevisions-V100",
        ".TemporaryItems",
    ]

    /// Folders that are really one document or one app. Projects are not looked for inside.
    static let bundleExtensions: Set<String> = [
        "app", "framework", "bundle", "plugin", "kext", "appex", "xcodeproj", "xcworkspace", "xcassets",
        "xcarchive", "playground", "dsym", "lproj", "rtfd", "photoslibrary", "musiclibrary", "tvlibrary",
        "imovielibrary", "fcpbundle", "logicx", "band", "sparsebundle", "vmwarevm", "pvm", "utm", "pkg",
    ]

    func find(in roots: [URL], progress: @escaping @Sendable (String) -> Void = { _ in }) -> Result {
        var walk = Walk(finder: self, progress: progress)
        let home = env.home.standardizedFileURL.path
        for root in roots {
            let path = root.standardizedFileURL.path
            var st = stat()
            guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, !exclusions.covers(path) else { continue }
            // A root inside a repository still answers to the .gitignore files above it.
            var above: [GitIgnore] = []
            var parent = (path as NSString).deletingLastPathComponent
            while parent.hasPrefix(home + "/") {
                if let ignore = GitIgnore(folder: parent) { above.insert(ignore, at: 0) }
                parent = (parent as NSString).deletingLastPathComponent
            }
            _ = walk.visit(path, depth: 0, project: nil, ignores: above, device: st.st_dev, isHome: path == home)
        }
        var result = Result(unreadable: walk.unreadable.map { URL(fileURLWithPath: $0) }, examined: walk.examined)
        result.folders = walk.found.map {
            BuildFolder(
                url: URL(fileURLWithPath: $0.path), kind: $0.kind, language: $0.language,
                projectModified: walk.projectNewest[$0.project],
                project: URL(fileURLWithPath: walk.projectPaths[$0.project]))
        }
        return result
    }

    /// Whether a project was worked on after `date`, judged by what lies directly in the
    /// build folder and the files beside it: a build, an install or an edit since the scan.
    static func changed(_ folder: URL, since date: Date) -> Bool {
        let limit = date.addingTimeInterval(1)
        if let activity = Walk.topActivity(folder.path), activity > limit { return true }
        let parent = folder.deletingLastPathComponent().path
        for name in (try? FileManager.default.contentsOfDirectory(atPath: parent)) ?? [] where name != ".DS_Store" {
            var st = stat()
            guard lstat(parent + "/" + name, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            if Walk.modified(st) > limit { return true }
        }
        return false
    }

    /// Whether a repository is checked out in a build folder. It can hold work that exists
    /// nowhere else: `pip install -e git+…` clones into `.venv/src`, and a worktree can sit in
    /// an ignored `build`. The places where SwiftPM and CMake put the sources they download
    /// themselves do not count.
    static func holdsRepository(_ folder: URL) -> Bool {
        var downloads: Set<String> = []
        if folder.lastPathComponent == ".build" {
            downloads = ["checkouts", "repositories", "index-build/checkouts", "index-build/repositories"]
        }
        if FSScan.exists(folder.appendingPathComponent("CMakeCache.txt")) { downloads.insert("_deps") }
        // Six levels reach an installed package: ".venv/lib/python3.14/site-packages/foo/.git".
        return FolderContents.holdsRepository(folder, depth: 6, skipping: downloads)
    }

    // MARK: - The walk

    private struct Found {
        var path: String
        var kind: BuildFolderKind
        var language: String
        var project: Int
    }

    /// What a project's marker file says about one folder name beside it.
    private struct Candidate {
        var name: String
        var kind: BuildFolderKind
        var language: String
        /// What proves that a tool made the folder.
        var proof: Proof
    }

    private enum Proof {
        /// The name alone is enough.
        case always
        /// One of these has to be inside the folder.
        case contains([String])
        /// The project's .gitignore has to list it.
        case ignored
        /// Either of the two.
        case ignoredOrContains([String])
        /// Xcode's build folder: ignored, or holding what xcodebuild writes.
        case xcodeBuild
    }

    private struct Walk {
        let finder: BuildFolderFinder
        let progress: @Sendable (String) -> Void
        var found: [Found] = []
        /// The newest change in each project, by the project's number.
        var projectNewest: [Date?] = []
        /// The top folder of each project.
        var projectPaths: [String] = []
        var unreadable: [String] = []
        var visited = 0
        var examined = 0

        /// Looks at one folder and everything below it. Returns the newest change it saw.
        mutating func visit(
            _ path: String, depth: Int, project: Int?, ignores: [GitIgnore], device: dev_t, isHome: Bool
        ) -> Date? {
            if Task.isCancelled { return nil }
            guard let dir = opendir(path) else {
                if depth <= 1 { unreadable.append(path) }
                // What is in there cannot be seen, so the project counts as in use.
                return project == nil ? nil : finder.env.now()
            }
            visited += 1
            if visited % 256 == 0 { progress(finder.env.display(URL(fileURLWithPath: path))) }

            var files = Set<String>()
            var folders: [String: stat] = [:]
            var newest: Date?
            func note(_ date: Date) { newest = max(newest ?? date, date) }

            // Every entry is looked at once, without following links. Names are only turned
            // into strings where they matter: folders, and files short enough to be a marker.
            let descriptor = dirfd(dir)
            while let entry = readdir(dir) {
                examined += 1
                let length = Int(entry.pointee.d_namlen)
                withUnsafePointer(to: &entry.pointee.d_name) { tuple in
                    tuple.withMemoryRebound(to: CChar.self, capacity: length + 1) { name in
                        if name[0] == 0x2E, length == 1 || (length == 2 && name[1] == 0x2E) { return }
                        var st = stat()
                        guard fstatat(descriptor, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return }
                        switch st.st_mode & S_IFMT {
                        case S_IFDIR:
                            folders[String(cString: name)] = st
                        case S_IFREG:
                            if length <= Self.longestMarker {
                                let text = String(cString: name)
                                if text == ".DS_Store" { return }
                                if Self.markerFiles.contains(text) { files.insert(text) }
                            }
                            note(Self.modified(st))
                        default:
                            break
                        }
                    }
                }
            }
            closedir(dir)

            // The home folder itself is never a project, whatever lies about in it: a stray
            // package.json there would make every project below look freshly changed.
            let candidates = isHome ? [] : Self.candidates(files: files, folders: folders)
            let isRepository = folders[".git"] != nil || files.contains(".git")
            var project = project
            let startsProject = !isHome && project == nil
                && (isRepository || !candidates.isEmpty || Self.hasMarker(files: files, folders: folders))
            if startsProject {
                projectNewest.append(nil)
                projectPaths.append(path)
                project = projectNewest.count - 1
            }
            var ignores = ignores
            if !isHome, files.contains(".gitignore"), let ignore = GitIgnore(folder: path) { ignores.append(ignore) }

            // Folders a marker file claims are never entered, proven or not.
            var claimed = Set<String>()
            var accepted = Set<String>()
            for candidate in candidates {
                guard let st = folders[candidate.name] else { continue }
                claimed.insert(candidate.name)
                guard !st.isInCloudOnly else { continue }
                let folder = path + "/" + candidate.name
                guard let project, !accepted.contains(candidate.name), !finder.exclusions.touches(folder) else { continue }
                guard proves(candidate.proof, folder: folder, ignores: ignores) else { continue }
                accepted.insert(candidate.name)
                found.append(Found(path: folder, kind: candidate.kind, language: candidate.language, project: project))
                // A build or an install is activity too: it changes the top of the folder.
                if let activity = Self.topActivity(folder) { note(activity) }
            }

            if depth < finder.maxDepth {
                for (name, st) in folders where !claimed.contains(name) {
                    // Folders that are not entered (.git, an .xcodeproj) count with their own
                    // date: committing or saving a project changes it.
                    note(Self.modified(st))
                    guard !st.isInCloudOnly, st.st_dev == device, !shouldSkip(name, in: path, isHome: isHome) else { continue }
                    let child = path + "/" + name
                    guard !finder.exclusions.covers(child) else { continue }
                    if let below = visit(child, depth: depth + 1, project: project, ignores: ignores, device: device, isHome: false) {
                        note(below)
                    }
                }
            }

            if startsProject, let project { projectNewest[project] = newest }
            return newest
        }

        private func shouldSkip(_ name: String, in parent: String, isHome: Bool) -> Bool {
            if isHome, name.hasPrefix(".") || BuildFolderFinder.homeSkips.contains(name) { return true }
            // Go's module cache holds other people's projects, read-only. Nothing in it is
            // build output of the user's own.
            if name == "pkg", parent.hasSuffix("/go") { return true }
            if BuildFolderFinder.skippedNames.contains(name) { return true }
            let ext = (name as NSString).pathExtension.lowercased()
            return !ext.isEmpty && BuildFolderFinder.bundleExtensions.contains(ext)
        }

        private func proves(_ proof: Proof, folder: String, ignores: [GitIgnore]) -> Bool {
            // A "!" line says the folder, or something in it, is kept under version control.
            // Then it is not only build output, whatever else speaks for it.
            if Self.verdict(folder, ignores) == false { return false }
            switch proof {
            case .always:
                return true
            case .contains(let names):
                return names.contains { Self.exists(folder + "/" + $0) }
            case .ignored:
                return Self.isIgnored(folder, ignores)
            case .ignoredOrContains(let names):
                return Self.isIgnored(folder, ignores) || names.contains { Self.exists(folder + "/" + $0) }
            case .xcodeBuild:
                if Self.isIgnored(folder, ignores) { return true }
                let inside = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
                // "Release" alone proves nothing: people keep finished releases in "build".
                return inside.contains { name in
                    name == "XCBuildData" || name.hasSuffix(".build") || name == "Intermediates.noindex"
                        || name.hasPrefix("Debug-iphone") || name.hasPrefix("Release-iphone")
                }
            }
        }

        /// The last word of the .gitignore files from the outermost in: a deeper file
        /// overrules the ones above it.
        /// Nil when none of them mentions the folder.
        private static func verdict(_ folder: String, _ ignores: [GitIgnore]) -> Bool? {
            var verdict: Bool?
            for ignore in ignores {
                if let v = ignore.verdict(forFolder: folder) { verdict = v }
            }
            return verdict
        }

        private static func isIgnored(_ folder: String, _ ignores: [GitIgnore]) -> Bool {
            verdict(folder, ignores) == true
        }

        private static func exists(_ path: String) -> Bool {
            var st = stat()
            return lstat(path, &st) == 0
        }

        static func modified(_ st: stat) -> Date {
            Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000)
        }

        /// When the folder or anything directly in it last changed.
        static func topActivity(_ folder: String) -> Date? {
            var newest: Date?
            var st = stat()
            if lstat(folder, &st) == 0 { newest = modified(st) }
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
                guard lstat(folder + "/" + name, &st) == 0 else { continue }
                let date = modified(st)
                newest = max(newest ?? date, date)
            }
            return newest
        }

        /// The files that mark a folder as a project.
        private static let projectMarkers: Set<String> = [
            "Cargo.toml", "pom.xml", "package.json", "pyproject.toml", "requirements.txt", "build.gradle",
            "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "Package.swift", "CMakeLists.txt",
        ]
        /// The file names the walk remembers: the markers, and what git leaves in a folder.
        private static let markerFiles: Set<String> = projectMarkers.union([".gitignore", ".git"])
        private static let longestMarker = markerFiles.map(\.utf8.count).max() ?? 0

        /// Whether the folder is a project at all, with or without a build folder in it.
        private static func hasMarker(files: Set<String>, folders: [String: stat]) -> Bool {
            !files.isDisjoint(with: projectMarkers) || folders.keys.contains { $0.hasSuffix(".xcodeproj") }
        }

        /// The folder names the marker files in a folder lay claim to.
        private static func candidates(files: Set<String>, folders: [String: stat]) -> [Candidate] {
            var out: [Candidate] = []
            if files.contains("Cargo.toml") {
                out.append(Candidate(name: "target", kind: .target, language: "Rust",
                                     proof: .contains(["CACHEDIR.TAG", ".rustc_info.json", "debug", "release"])))
            }
            if files.contains("pom.xml") {
                out.append(Candidate(name: "target", kind: .target, language: "Maven",
                                     proof: .ignoredOrContains(["classes", "maven-status", "generated-sources", "test-classes", "maven-archiver"])))
            }
            if files.contains("package.json") {
                out.append(Candidate(name: "node_modules", kind: .nodeModules, language: "Node", proof: .always))
                out.append(Candidate(name: ".next", kind: .output, language: "Node", proof: .always))
                out.append(Candidate(name: ".nuxt", kind: .output, language: "Node", proof: .always))
                out.append(Candidate(name: "dist", kind: .output, language: "Node", proof: .ignored))
                out.append(Candidate(name: "build", kind: .output, language: "Node", proof: .ignored))
            }
            if files.contains("pyproject.toml") || files.contains("requirements.txt") {
                out.append(Candidate(name: ".venv", kind: .venv, language: "Python", proof: .contains(["pyvenv.cfg"])))
                out.append(Candidate(name: "venv", kind: .venv, language: "Python", proof: .contains(["pyvenv.cfg"])))
            }
            if ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"].contains(where: files.contains) {
                out.append(Candidate(name: "build", kind: .output, language: "Gradle",
                                     proof: .ignoredOrContains(["intermediates", "outputs", "tmp", "generated", "classes", "libs", "kotlin", "reports", "test-results"])))
                out.append(Candidate(name: ".gradle", kind: .output, language: "Gradle", proof: .always))
            }
            if files.contains("Package.swift") {
                out.append(Candidate(name: ".build", kind: .output, language: "Swift", proof: .always))
            }
            if folders.keys.contains(where: { $0.hasSuffix(".xcodeproj") }) {
                out.append(Candidate(name: "build", kind: .output, language: "Xcode", proof: .xcodeBuild))
            }
            if files.contains("CMakeLists.txt") {
                out.append(Candidate(name: "build", kind: .output, language: "CMake", proof: .contains(["CMakeCache.txt"])))
            }
            return out
        }
    }
}

/// Turns the build folders found into the four rows of the panel.
struct BuildFolderScanner: Sendable {
    let context: AppContext
    /// The command lines of running programs, or nil when they cannot be listed.
    let running: [String]?

    init(context: AppContext, running: [String]? = []) {
        self.context = context
        self.running = running
    }

    /// Why a folder set in Settings is not searched, or nil when it is. Sauber removes
    /// nothing outside the home folder, so it does not list anything there either.
    func problem(with folder: URL) -> String? {
        let env = context.env
        if !DeveloperPaths.isInside(folder, env.home) {
            return L("\(env.display(folder)) is outside your home folder, so build folders in it are not listed.")
        }
        return FSScan.isFolder(folder) ? nil : L("\(env.display(folder)) was not found, so build folders in it are not listed.")
    }

    private var chosenFolders: [URL] {
        context.settings.value.projectFolders.map { context.env.expand($0).standardizedFileURL }
    }

    /// The folders searched: the ones set in Settings, or the home folder if none is set.
    func roots() -> [URL] {
        guard !chosenFolders.isEmpty else { return [context.env.home] }
        let set = chosenFolders.filter { problem(with: $0) == nil }
        // A folder inside another one on the list would be walked twice.
        return set.filter { url in !set.contains { $0.path != url.path && DeveloperPaths.isInside(url, $0) } }
            .reduce(into: [URL]()) { kept, url in
                if !kept.contains(where: { $0.path == url.path }) { kept.append(url) }
            }
    }

    func scan(progress: @escaping @Sendable (String) -> Void) async -> (rows: [DeveloperRow], notes: [String]) {
        let env = context.env
        let settings = context.settings.value
        let method = CleanMethod.delete
        let finder = BuildFolderFinder(env: env, exclusions: settings.exclusions.map { env.expand($0) })
        let result = finder.find(in: roots(), progress: progress)

        let safety = PathSafety(env: env)
        let (folders, checkouts) = await Self.withoutRepositories(
            result.folders.filter { safety.isSafe($0.url, method: method) })
        let measures = await FSScan.measure(all: folders.map(\.url))
        let cutoff = env.now().addingTimeInterval(-Double(settings.staleBuildFolderDays) * 86_400)

        // A server can run for months from the environment of a project nobody edits, and a
        // background job may start from it tonight. Such a project is in use, whatever its
        // files' dates say. So is every project when the running programs are not known.
        let inUse = running.map { CommandText($0 + RunningCommands.backgroundJobs(env)) }

        var byKind: [BuildFolderKind: [(folder: BuildFolder, part: DeveloperPart)]] = [:]
        for (folder, measure) in zip(folders, measures) where measure.bytes > 0 {
            let old = folder.projectModified.map { $0 < cutoff } ?? false
            let stale = old && !(inUse.map { $0.names(folder.project ?? folder.url) } ?? true)
            let name = folder.url.lastPathComponent
            let part = DeveloperPart(
                id: "build.\(folder.kind.rawValue):" + folder.url.path,
                title: L("\(name) in \(env.display(folder.url.deletingLastPathComponent()))"),
                paths: [folder.url], method: method, bytes: measure.bytes, items: max(measure.files, 1), stale: stale,
                modified: folder.projectModified)
            byKind[folder.kind, default: []].append((folder, part))
        }

        var rows: [DeveloperRow] = []
        for kind in BuildFolderKind.allCases {
            guard let found = byKind[kind], !found.isEmpty else { continue }
            let sorted = found.sorted { $0.part.bytes > $1.part.bytes }
            rows.append(DeveloperRow(
                id: Self.rowID(kind), title: Self.title(kind, sorted.map(\.folder)),
                detail: Self.detail(kind, sorted.map(\.folder)),
                evidence: sorted.prefix(4).map { env.display($0.folder.url) }.joined(separator: "\n")
                    + (sorted.count > 4 ? "\n" + L("and \(sorted.count - 4) more") : ""),
                layout: .bar, parts: sorted.map(\.part), freshIsSafe: true, showsTotal: true,
                why: Self.why(kind, days: settings.staleBuildFolderDays),
                whatHappens: settings.cacheRemoval == .trash
                    ? L("The folders go to the Trash. Source files are not touched.")
                    : L("The folders are deleted. Source files are not touched.")))
        }
        rows.sort { $0.totalBytes > $1.totalBytes }

        let notes = chosenFolders.compactMap(problem(with:)) + result.unreadable.map {
            L("\(env.display($0)) could not be read, so build folders in it are not listed.")
        } + (checkouts.isEmpty ? [] : [Self.repositoryNote(checkouts.map { env.display($0.url) })])
        return (rows, notes)
    }

    /// The folders that hold nothing but build output, and the ones a repository is checked
    /// out in. Those are not offered at all.
    private static func withoutRepositories(_ folders: [BuildFolder]) async -> (free: [BuildFolder], checkouts: [BuildFolder]) {
        let holds = await withTaskGroup(of: (Int, Bool).self) { group in
            for (i, folder) in folders.enumerated() {
                group.addTask { (i, BuildFolderFinder.holdsRepository(folder.url)) }
            }
            var out = [Bool](repeating: true, count: folders.count)
            for await (i, held) in group { out[i] = held }
            return out
        }
        return (zip(folders, holds).filter { !$1 }.map(\.0), zip(folders, holds).filter { $1 }.map(\.0))
    }

    static func repositoryNote(_ shown: [String]) -> String {
        guard let first = shown.first, shown.count > 1 else {
            return L("\(shown.first ?? "") has a source code repository in it, so it is not listed.")
        }
        return L("\(shown.count) build folders have a source code repository in them, so they are not listed. One is \(first).")
    }

    static func rowID(_ kind: BuildFolderKind) -> String {
        switch kind {
        case .target: "build.target"
        case .nodeModules: "build.nodeModules"
        case .output: "build.output"
        case .venv: "build.venv"
        }
    }

    /// The row's name: the folder names it stands for, most frequent first. "build, dist".
    static func title(_ kind: BuildFolderKind, _ folders: [BuildFolder]) -> String {
        switch kind {
        case .target: return "target"
        case .nodeModules: return "node_modules"
        case .output, .venv:
            var counts: [String: Int] = [:]
            for f in folders { counts[f.url.lastPathComponent, default: 0] += 1 }
            let names = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
            return names.prefix(3).joined(separator: ", ")
        }
    }

    /// "Rust · 10 projects", "Node · 180 folders", "Python · 43 environments".
    static func detail(_ kind: BuildFolderKind, _ folders: [BuildFolder]) -> String {
        var languages: [String] = []
        for f in folders where !languages.contains(f.language) { languages.append(f.language) }
        let language: String = switch languages.count {
        case 1: languages[0]
        // The two in the order they were always named: "Rust and Maven".
        case 2 where kind == .target: L("\(languages.max() ?? "") and \(languages.min() ?? "")")
        default: L("Mixed")
        }
        let n = folders.count
        let count: String = switch kind {
        case .target: L("\(n) projects")
        case .nodeModules, .output: L("\(n) folders")
        case .venv: L("\(n) environments")
        }
        return "\(language) · \(count)"
    }

    static func why(_ kind: BuildFolderKind, days: Int) -> String {
        let what: String = switch kind {
        case .target: L("Compiled output. The next build makes it again.")
        case .nodeModules: L("Installed packages. `npm install` puts them back.")
        case .output: L("Build output. The next build makes it again.")
        case .venv: L("Python environments. They are made again from the project's requirements.")
        }
        return what + Localization.gap + L("Selected where the project was not touched for \(days) days and nothing runs from it.")
    }
}
