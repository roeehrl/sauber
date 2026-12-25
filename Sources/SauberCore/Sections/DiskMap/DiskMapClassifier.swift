import Darwin
import Foundation

/// What the Disk Map thinks of a folder or a file, and why.
public struct DiskMapVerdict: Sendable, Codable, Equatable {
    public var state: SafetyState
    /// The section that offers to clear it.
    public var section: SectionID?
    /// One or two plain sentences: what it is and what clearing it costs.
    public var reason: String
    /// The id of the pattern that decided.
    public var pattern: String

    public init(state: SafetyState, section: SectionID?, reason: String, pattern: String) {
        self.state = state
        self.section = section
        self.reason = reason
        self.pattern = pattern
    }
}

/// One line of the table the Disk Map colours the disk by.
///
/// The table says the same as the cleaning sections do: what they select for the user is
/// "safe" here, what they list unselected is "worth a look", and everything else is kept.
/// Nothing is ever removed on the strength of this table: the map only shows.
public struct DiskMapPattern: Sendable, Identifiable, Equatable {
    /// Where the pattern looks.
    public enum Place: Sendable, Equatable {
        /// A folder at a fixed place below home: "Library/Caches". A "*" stands for any run
        /// of characters within one name.
        case home(String)
        /// A folder with one of these names inside a project, when one of the `beside` files
        /// is next to it, or one of the `holding` files is in it. That is what tells a build
        /// folder from a folder that happens to be called "build".
        case projectFolder(names: [String], beside: [String], holding: [String])
        /// A file with one of these extensions anywhere in Downloads.
        case downloadedFile(extensions: [String])
        /// A file at least as large as the "large file" setting, in the user's own folders.
        case largeFile
    }

    /// What has to be true as well.
    public enum Test: Sendable, Equatable {
        case always
        /// Nothing in the project has changed for the "stale build folders" number of days.
        case projectUntouched
        /// The simulator has not been started for the "stale simulators" number of days.
        case simulatorUnused
        /// A newer version sits beside it.
        case olderVersion
        /// The Colima profile's virtual machine is not running.
        case colimaStopped
        /// No running Colima profile has the disk attached.
        case colimaDiskDetached
        /// Not opened or changed for `DiskMapClassifier.installerAgeDays` days.
        case installerUnused
        /// Not opened or changed for the "old file" number of days.
        case fileUnused
    }

    public var id: String
    public var place: Place
    public var test: Test
    /// The state when the test passes.
    public var state: SafetyState
    public var section: SectionID?
    public var reason: String
    /// For build folders: the reason when the project is still being worked on. Such a
    /// folder is worth a look rather than safe. Every other pattern leaves alone what fails
    /// its test.
    public var freshReason: String?

    public init(
        _ id: String, _ place: Place, _ test: Test = .always, _ state: SafetyState, _ section: SectionID?,
        _ reason: String, freshReason: String? = nil
    ) {
        self.id = id
        self.place = place
        self.test = test
        self.state = state
        self.section = section
        self.reason = reason
        self.freshReason = freshReason
    }

    private static let buildFreshReason =
        "A build folder in a project you worked on in the last {buildDays} days. It can be rebuilt, but the next build takes longer."

    /// The table. In the reasons, {buildDays}, {simulatorDays}, {installerDays} and {fileAge}
    /// are filled in from Settings. Where two patterns match the same folder, the one for the
    /// deeper path wins, and of two for the same path the earlier one.
    public static let all: [DiskMapPattern] = [
        // System Junk: what apps write and rebuild on their own.
        DiskMapPattern(
            "logs", .home("Library/Logs"), .always, .safe, .systemJunk,
            "Logs record what apps did. Apps start new ones the next time they run."),
        DiskMapPattern(
            "caches", .home("Library/Caches"), .always, .safe, .systemJunk,
            "Caches hold copies of things apps can fetch or work out again. Apps rebuild what they need."),
        DiskMapPattern(
            "container-caches", .home("Library/Containers/*/Data/Library/Caches"), .always, .safe, .systemJunk,
            "The cache of a sandboxed app. The app rebuilds what it needs."),
        DiskMapPattern(
            "group-container-caches", .home("Library/Group Containers/*/Library/Caches"), .always, .safe, .systemJunk,
            "A cache shared by one maker's apps. The apps rebuild what they need."),

        // Developer: package caches. Each tool downloads its packages again.
        DiskMapPattern(
            "gradle-caches", .home(".gradle/caches"), .always, .safe, .developer,
            "Packages Gradle downloaded. The next build downloads them again."),
        DiskMapPattern(
            "uv-cache", .home(".cache/uv"), .always, .safe, .developer,
            "Packages uv downloaded. uv fetches them again when a project asks for them."),
        DiskMapPattern(
            "go-build-cache", .home("Library/Caches/go-build"), .always, .safe, .developer,
            "Go's build cache. The next build fills it again."),
        DiskMapPattern(
            "cocoapods-cache", .home("Library/Caches/CocoaPods"), .always, .safe, .developer,
            "Pods CocoaPods downloaded. The next install downloads them again."),
        DiskMapPattern(
            "pnpm-store", .home("Library/pnpm/store"), .always, .safe, .developer,
            "Packages pnpm downloaded. The next install downloads them again."),
        DiskMapPattern(
            "playwright-browsers", .home("Library/Caches/ms-playwright"), .always, .safe, .developer,
            "Browsers Playwright downloaded for tests. It downloads them again when a test needs them."),
        DiskMapPattern(
            "npm-cache", .home(".npm/_cacache"), .always, .safe, .developer,
            "Packages npm downloaded. The next install downloads them again."),
        DiskMapPattern(
            "cargo-registry", .home(".cargo/registry/cache"), .always, .safe, .developer,
            "Crates Cargo downloaded. The next build downloads them again."),

        // Developer: Xcode.
        DiskMapPattern(
            "derived-data", .home("Library/Developer/Xcode/DerivedData"), .always, .safe, .developer,
            "Build products and indexes. Xcode makes them again when you open a project."),
        DiskMapPattern(
            "simulator-caches", .home("Library/Developer/CoreSimulator/Caches"), .always, .safe, .developer,
            "Caches the simulators share. They are rebuilt when a simulator starts."),
        DiskMapPattern(
            "old-simulators", .home("Library/Developer/CoreSimulator/Devices/*"), .simulatorUnused, .safe, .developer,
            "A simulator that has not been started for {simulatorDays} days. Xcode can create it again."),
        DiskMapPattern(
            "old-device-support", .home("Library/Developer/Xcode/* DeviceSupport/*"), .olderVersion, .safe, .developer,
            "Symbols for an older system version. Xcode copies them again when a device with that version is connected."),

        // Developer: build folders, by how long the project has been left alone.
        DiskMapPattern(
            "build-target", .projectFolder(names: ["target"], beside: ["Cargo.toml", "pom.xml"], holding: []),
            .projectUntouched, .safe, .developer,
            "A build folder in a project that has not changed for {buildDays} days. The next build makes it again.",
            freshReason: buildFreshReason),
        DiskMapPattern(
            "build-node-modules", .projectFolder(names: ["node_modules"], beside: ["package.json"], holding: []),
            .projectUntouched, .safe, .developer,
            "Packages of a project that has not changed for {buildDays} days. The next install downloads them again.",
            freshReason: "Packages of a project you worked on in the last {buildDays} days. They can be installed again, but that takes a while."),
        DiskMapPattern(
            "build-output",
            .projectFolder(
                names: ["build", "dist"],
                beside: [
                    "package.json", "build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts",
                    "CMakeLists.txt", "pyproject.toml", "setup.py", "pubspec.yaml",
                ],
                holding: []),
            .projectUntouched, .safe, .developer,
            "A build folder in a project that has not changed for {buildDays} days. The next build makes it again.",
            freshReason: buildFreshReason),
        DiskMapPattern(
            "build-venv", .projectFolder(names: [".venv", "venv"], beside: [], holding: ["pyvenv.cfg"]),
            .projectUntouched, .safe, .developer,
            "The Python environment of a project that has not changed for {buildDays} days. It can be created again from the project's requirements.",
            freshReason: "The Python environment of a project you worked on in the last {buildDays} days. It can be created again, but that takes a while."),

        // Developer: containers. A stopped profile's disk holds its images and volumes.
        DiskMapPattern(
            "colima-stopped", .home(".colima/_lima/colima*"), .colimaStopped, .review, .developer,
            "A Colima profile that is not running. Its disk holds that profile's images, containers and volumes."),
        DiskMapPattern(
            "colima-disk", .home(".colima/_lima/_disks/*"), .colimaDiskDetached, .review, .developer,
            "The data disk of a Colima profile that is not running. It holds that profile's images, containers and volumes."),

        // Developer: AI tools. Session history holds data; caches and logs do not.
        DiskMapPattern(
            "model-downloads", .home(".cache/huggingface"), .always, .review, .developer,
            "Models you downloaded. They can be downloaded again, but that takes a while."),
        DiskMapPattern(
            "claude-sessions", .home(".claude/projects"), .always, .review, .developer,
            "The history of your sessions with an AI coding tool. Only you can tell whether you still need it."),
        DiskMapPattern(
            "claude-file-history", .home(".claude/file-history"), .always, .review, .developer,
            "Earlier versions of files an AI coding tool changed. Only you can tell whether you still need them."),
        DiskMapPattern(
            "codex-sessions", .home(".codex/sessions"), .always, .review, .developer,
            "The history of your sessions with an AI coding tool. Only you can tell whether you still need it."),
        DiskMapPattern(
            "codex-archived-sessions", .home(".codex/archived_sessions"), .always, .review, .developer,
            "Archived sessions of an AI coding tool. Only you can tell whether you still need them."),
        DiskMapPattern(
            "gemini-sessions", .home(".gemini/tmp"), .always, .review, .developer,
            "The history of your sessions with an AI coding tool. Only you can tell whether you still need it."),
        DiskMapPattern(
            "claude-cache", .home(".claude/cache"), .always, .safe, .developer,
            "The cache of an AI coding tool. The tool rebuilds what it needs."),
        DiskMapPattern(
            "claude-debug", .home(".claude/debug"), .always, .safe, .developer,
            "Debug logs of an AI coding tool. It starts new ones the next time it runs."),
        DiskMapPattern(
            "claude-shell-snapshots", .home(".claude/shell-snapshots"), .always, .safe, .developer,
            "Copies of your shell setup an AI coding tool takes at the start of each session. It takes new ones."),
        DiskMapPattern(
            "codex-runtimes", .home(".cache/codex-runtimes"), .always, .safe, .developer,
            "Runtimes an AI coding tool downloaded. It downloads them again when it needs them."),

        // Large & Old Files: the user's own files. Only they can tell.
        DiskMapPattern(
            "old-installers", .downloadedFile(extensions: ["dmg", "pkg", "mpkg", "iso", "xip", "ipsw"]),
            .installerUnused, .review, .largeFiles,
            "An installer you have not opened for {installerDays} days. It can usually be downloaded again."),
        DiskMapPattern(
            "large-old-files", .largeFile, .fileUnused, .review, .largeFiles,
            "A large file you have not opened or changed for {fileAge}."),
    ]
}

/// What the classifier says about a folder while a scan walks past it.
enum DiskMapRuling: Sendable, Equatable {
    /// Decided: everything inside is in this state unless a deeper pattern says otherwise.
    case fixed(DiskMapVerdict)
    /// A build folder. Whether it is stale is known only once the project around it has been
    /// read to the end, so the scan decides when it leaves the project.
    case byProjectAge(stale: DiskMapVerdict, fresh: DiskMapVerdict)
}

/// Decides which state a folder or a file is in, from the table of patterns.
///
/// It only reads, and it is unsure in one direction only: anything it cannot check stays
/// "keep". A folder that the cleaning engine would refuse to touch is never called safe.
public struct DiskMapClassifier: Sendable {
    /// How long an installer in Downloads sits untouched before it is worth a look.
    public static let installerAgeDays = 30

    /// Where a walk is, as far as the patterns are concerned. Cheap to copy: a walk makes
    /// one for every folder it enters.
    struct Cursor: Sendable, Equatable {
        enum Zone: Sendable { case outside, home, apps, user }

        /// The places in the pattern table that the path so far leads to.
        var nodes: [Int] = []
        var zone: Zone = .outside
        var inDownloads = false
        /// Folder names such as "target" count as build folders here.
        var inProjects = false
        /// Inside a path the user excluded in Settings: nothing here is classified.
        var excluded = false
        /// Inside an app, a library or another folder that Finder shows as one file.
        var inPackage = false
        /// Outside home: how many of the names that lead to the home folder the path so far
        /// has matched, or -1 when it leads somewhere else. A scan of the whole disk starts
        /// above home and has to notice when it gets there.
        var toHome = -1
    }

    /// Where a scan starts: the cursor for a folder and the verdict it inherits from the
    /// folders above it.
    struct Start: Sendable, Equatable {
        var cursor: Cursor
        var verdict: DiskMapVerdict?
    }

    private struct TrieNode: Sendable {
        var exact: [String: Int] = [:]
        /// Names with a "*" in them, as the text before and after it.
        var globs: [(prefix: String, suffix: String, node: Int)] = []
        var patterns: [Int] = []
        var excluded = false
        var projectRoot = false
    }

    public let env: SystemEnvironment
    public let settings: SauberSettings
    /// The table with the reasons filled in from Settings.
    public let patterns: [DiskMapPattern]

    private let safety: PathSafety
    private let trie: [TrieNode]
    /// Build-folder patterns by folder name.
    private let named: [String: [Int]]
    private let installers: [String: Int]
    private let largeFile: Int?
    private let homePath: String
    /// The names that lead from the top of the disk to the home folder.
    private let homeParts: [String]
    private let wholeHomeIsProjects: Bool
    /// A project that changed after this is still being worked on.
    let staleCutoff: Date
    private let simulatorCutoff: Date
    private let installerCutoff: Date
    private let oldFileCutoff: Date

    /// Folders that Finder shows as one file. Nothing inside them is judged on its own.
    private static let packageExtensions: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "kext", "xpc", "xcarchive", "photoslibrary",
        "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "theater", "logicx", "band",
        "sparsebundle", "vmwarevm", "pvm", "utm",
    ]

    public init(env: SystemEnvironment, settings: SauberSettings) {
        self.env = env
        self.settings = settings
        self.safety = PathSafety(env: env)
        self.homePath = env.home.standardizedFileURL.path
        self.homeParts = env.home.standardizedFileURL.path.split(separator: "/").map(String.init)
        let now = env.now()
        let day: TimeInterval = 86_400
        self.staleCutoff = now.addingTimeInterval(-Double(settings.staleBuildFolderDays) * day)
        self.simulatorCutoff = now.addingTimeInterval(-Double(settings.staleSimulatorDays) * day)
        self.installerCutoff = now.addingTimeInterval(-Double(Self.installerAgeDays) * day)
        self.oldFileCutoff = now.addingTimeInterval(-Double(settings.oldFileMinimumDays) * day)

        let fileAge: String = {
            let days = settings.oldFileMinimumDays
            if days >= 365, days % 365 == 0 { return days == 365 ? "a year" : "\(days / 365) years" }
            return "\(days) days"
        }()
        func filled(_ text: String) -> String {
            text.replacingOccurrences(of: "{buildDays}", with: String(settings.staleBuildFolderDays))
                .replacingOccurrences(of: "{simulatorDays}", with: String(settings.staleSimulatorDays))
                .replacingOccurrences(of: "{installerDays}", with: String(Self.installerAgeDays))
                .replacingOccurrences(of: "{fileAge}", with: fileAge)
        }
        let patterns = DiskMapPattern.all.map { p in
            var p = p
            p.reason = filled(p.reason)
            p.freshReason = p.freshReason.map(filled)
            return p
        }
        self.patterns = patterns

        var trie = [TrieNode()]
        /// The trie node for a path below home, made on the way if it is not there yet.
        func insert(_ components: [String]) -> Int {
            var at = 0
            for name in components {
                if let star = name.firstIndex(of: "*") {
                    let prefix = String(name[..<star]), suffix = String(name[name.index(after: star)...])
                    if let found = trie[at].globs.first(where: { $0.prefix == prefix && $0.suffix == suffix }) {
                        at = found.node
                    } else {
                        trie.append(TrieNode())
                        trie[at].globs.append((prefix, suffix, trie.count - 1))
                        at = trie.count - 1
                    }
                } else if let next = trie[at].exact[name] {
                    at = next
                } else {
                    trie.append(TrieNode())
                    trie[at].exact[name] = trie.count - 1
                    at = trie.count - 1
                }
            }
            return at
        }
        /// The parts of a path from Settings below home, or nil if it is somewhere else.
        func partsBelowHome(_ path: String) -> [String]? {
            let full = env.expand(path).standardizedFileURL.path
            let home = env.home.standardizedFileURL.path
            if full == home { return [] }
            guard full.hasPrefix(home + "/") else { return nil }
            return full.dropFirst(home.count + 1).split(separator: "/").map(String.init)
        }

        var named: [String: [Int]] = [:]
        var installers: [String: Int] = [:]
        var largeFile: Int?
        for (i, p) in patterns.enumerated() {
            switch p.place {
            case .home(let path):
                let node = insert(path.split(separator: "/").map(String.init))
                trie[node].patterns.append(i)
            case .projectFolder(let names, _, _):
                for name in names { named[name, default: []].append(i) }
            case .downloadedFile(let extensions):
                for ext in extensions where installers[ext] == nil { installers[ext] = i }
            case .largeFile:
                if largeFile == nil { largeFile = i }
            }
        }
        var wholeHome = settings.projectFolders.isEmpty
        for folder in settings.projectFolders {
            guard let parts = partsBelowHome(folder) else { continue }
            if parts.isEmpty { wholeHome = true } else { trie[insert(parts)].projectRoot = true }
        }
        for excluded in settings.exclusions {
            guard let parts = partsBelowHome(excluded) else { continue }
            trie[insert(parts)].excluded = true
        }
        self.trie = trie
        self.named = named
        self.installers = installers
        self.largeFile = largeFile
        self.wholeHomeIsProjects = wholeHome
    }

    // MARK: - One path

    /// The verdict for one folder or file, worked out from scratch. Nil means "keep".
    /// For a build folder this reads the project around it to find out how old it is.
    public func verdict(for url: URL) -> DiskMapVerdict? {
        guard let parts = belowHome(url), !parts.isEmpty else { return nil }
        if FSScan.isFolder(url) { return start(at: url).verdict }
        // A file takes the verdict of the folder it is in, or is judged on its own.
        let above = start(at: url.standardizedFileURL.deletingLastPathComponent())
        if above.verdict != nil || above.cursor.excluded { return above.verdict }
        let path = url.standardizedFileURL.path
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return fileVerdict(
            above.cursor, path: path, bytes: Int64(st.st_blocks) * 512, modified: Self.date(st.st_mtimespec),
            accessed: Self.date(st.st_atimespec), created: Self.date(st.st_birthtimespec))
    }

    /// The cursor for a folder and the verdict the folders above hand down to it, found by
    /// going down from home one name at a time.
    func start(at folder: URL) -> Start {
        guard let parts = belowHome(folder) else {
            // Above home, on the way to it, or somewhere else altogether.
            let names = folder.standardizedFileURL.path.split(separator: "/").map(String.init)
            let onTheWay = names.count < homeParts.count && Array(homeParts.prefix(names.count)) == names
            return Start(cursor: Cursor(toHome: onTheWay ? names.count : -1), verdict: nil)
        }
        var cursor = homeCursor
        var verdict: DiskMapVerdict?
        var path = homePath
        for name in parts {
            let parent = path
            path += "/" + name
            cursor = step(cursor, into: name)
            if cursor.excluded {
                // What the user excluded is kept, whatever the folders above it are.
                verdict = nil
                continue
            }
            switch ruling(cursor, path: path, name: name, inherited: verdict != nil) {
            case .fixed(let v): verdict = v
            case .byProjectAge(let stale, let fresh): verdict = projectIsStale(project: parent, buildFolder: path) ? stale : fresh
            case nil: break
            }
        }
        return Start(cursor: cursor, verdict: verdict)
    }

    // MARK: - While walking

    /// The cursor for the home folder itself.
    var homeCursor: Cursor {
        Cursor(nodes: [0], zone: .home, inDownloads: false, inProjects: false, excluded: trie[0].excluded, inPackage: false)
    }

    /// The cursor for a folder called `name` inside the folder `cursor` is for.
    func step(_ cursor: Cursor, into name: String) -> Cursor {
        guard cursor.zone != .outside else {
            guard cursor.toHome >= 0, cursor.toHome < homeParts.count, homeParts[cursor.toHome] == name else { return Cursor() }
            return cursor.toHome + 1 == homeParts.count ? homeCursor : Cursor(toHome: cursor.toHome + 1)
        }
        var next = cursor
        if cursor.zone == .home {
            // Library, hidden folders and ~/Applications belong to programs. The rest is the
            // user's own: only there do folder names and file ages mean anything.
            let own = !(name == "Library" || name == "Applications" || name.hasPrefix("."))
            next.zone = own ? .user : .apps
            next.inDownloads = name == "Downloads"
            next.inProjects = own && wholeHomeIsProjects
        }
        // Past every pattern there is nothing more to look up.
        if !cursor.nodes.isEmpty {
            var nodes: [Int] = []
            for at in cursor.nodes {
                let node = trie[at]
                if let exact = node.exact[name] { nodes.append(exact) }
                for glob in node.globs
                where name.count >= glob.prefix.count + glob.suffix.count && name.hasPrefix(glob.prefix) && name.hasSuffix(glob.suffix) {
                    nodes.append(glob.node)
                }
            }
            next.nodes = nodes
            for at in nodes {
                if trie[at].excluded { next.excluded = true }
                if trie[at].projectRoot { next.inProjects = true }
            }
        }
        if !next.inPackage, let dot = name.lastIndex(of: "."), dot != name.startIndex {
            let ext = name[name.index(after: dot)...].lowercased()
            if Self.packageExtensions.contains(ext) { next.inPackage = true }
        }
        return next
    }

    /// What the table says about the folder at `path`, whose cursor is `cursor`. `inherited`
    /// says that a folder above it already has a verdict: then names alone decide nothing.
    func ruling(_ cursor: Cursor, path: String, name: String, inherited: Bool) -> DiskMapRuling? {
        guard cursor.zone != .outside, !cursor.excluded else { return nil }
        for at in cursor.nodes {
            for i in trie[at].patterns where passes(patterns[i], path: path) {
                guard safety.isSafe(URL(fileURLWithPath: path), method: .deleteContents) else { return nil }
                return .fixed(verdict(patterns[i]))
            }
        }
        guard !inherited, cursor.inProjects, !cursor.inPackage, let candidates = named[name] else { return nil }
        for i in candidates {
            let p = patterns[i]
            guard case .projectFolder(_, let beside, let holding) = p.place else { continue }
            let parent = (path as NSString).deletingLastPathComponent
            let marked = beside.contains { Self.exists(parent + "/" + $0) } || holding.contains { Self.exists(path + "/" + $0) }
            guard marked, safety.isSafe(URL(fileURLWithPath: path), method: .deleteContents) else { continue }
            let stale = verdict(p)
            // "Everything" in the Developer settings selects build folders whatever their age.
            if settings.developerScope == .everything {
                return .fixed(DiskMapVerdict(
                    state: p.state, section: p.section, reason: "A build folder. The next build makes it again.", pattern: p.id))
            }
            let fresh = DiskMapVerdict(state: .review, section: p.section, reason: p.freshReason ?? p.reason, pattern: p.id)
            return .byProjectAge(stale: stale, fresh: fresh)
        }
        return nil
    }

    /// The verdict for a file in a folder whose cursor is `cursor`, when the folders above
    /// have none. Only the user's own folders are looked at.
    func fileVerdict(
        _ cursor: Cursor, path: String, bytes: Int64, modified: Date, accessed: Date, created: Date
    ) -> DiskMapVerdict? {
        guard cursor.zone == .user, !cursor.excluded, !cursor.inPackage else { return nil }
        let large = bytes >= settings.largeFileMinimumBytes
        guard large || cursor.inDownloads else { return nil }
        let lastUsed = max(modified, accessed, created)
        if cursor.inDownloads, lastUsed < installerCutoff {
            let ext = (path as NSString).pathExtension.lowercased()
            if let i = installers[ext], safety.isSafe(URL(fileURLWithPath: path), method: .trash) {
                return verdict(patterns[i])
            }
        }
        if large, let i = largeFile, lastUsed < oldFileCutoff, safety.isSafe(URL(fileURLWithPath: path), method: .trash) {
            return verdict(patterns[i])
        }
        return nil
    }

    /// Whether nothing in a project has changed since the cut-off: neither its own files nor
    /// what is in the build folder being judged. Other build folders in it do not count.
    func projectIsStale(project: String, buildFolder: String) -> Bool {
        var newest = Date.distantPast
        var sawSomething = false
        FSScan.walk(URL(fileURLWithPath: project)) { e in
            switch e.kind {
            case .folder:
                if e.depth > 0, e.path != buildFolder, !e.path.hasPrefix(buildFolder + "/"), isBuildFolder(e.path) {
                    return .skipChildren
                }
                newest = max(newest, e.modified)
                sawSomething = true
            case .file:
                newest = max(newest, e.modified)
                sawSomething = true
            case .symlink, .other, .unreadable:
                break
            }
            // One recent change settles it.
            return newest >= staleCutoff ? .stop : .proceed
        }
        return sawSomething && newest < staleCutoff
    }

    // MARK: - Tests

    private func verdict(_ p: DiskMapPattern) -> DiskMapVerdict {
        DiskMapVerdict(state: p.state, section: p.section, reason: p.reason, pattern: p.id)
    }

    /// Whether a folder has a build folder's name and the file that proves it is one.
    private func isBuildFolder(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        guard let candidates = named[name] else { return false }
        let parent = (path as NSString).deletingLastPathComponent
        return candidates.contains { i in
            guard case .projectFolder(_, let beside, let holding) = patterns[i].place else { return false }
            return beside.contains { Self.exists(parent + "/" + $0) } || holding.contains { Self.exists(path + "/" + $0) }
        }
    }

    private func passes(_ p: DiskMapPattern, path: String) -> Bool {
        switch p.test {
        case .always: true
        case .simulatorUnused: simulatorIsUnused(path)
        case .olderVersion: hasNewerSibling(path)
        case .colimaStopped: colimaIsStopped(path)
        case .colimaDiskDetached: Self.exists(path + "/datadisk") && !Self.exists(path + "/in_use_by")
        // These belong to build folders and files, which are judged elsewhere.
        case .projectUntouched, .installerUnused, .fileUnused: false
        }
    }

    /// A simulator's `device.plist` says when it was last started. One that is running, or
    /// that says nothing, is left alone.
    private func simulatorIsUnused(_ path: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: path + "/device.plist"),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        // 3 is "booted".
        if let state = plist["state"] as? Int, state == 3 { return false }
        let dates = ["lastBootedAt", "lastUsedAt"].compactMap { plist[$0] as? Date }
        guard let last = dates.max() else { return false }
        return last < simulatorCutoff
    }

    /// Device support folders are named "iPhone18,2 26.1 (23B85)". The ones for the newest
    /// system version stay.
    private func hasNewerSibling(_ path: String) -> Bool {
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
        let siblings = FSScan.children(parent).filter { FSScan.isFolder($0) }
        guard siblings.count > 1 else { return false }
        let mine = Self.version(in: (path as NSString).lastPathComponent)
        guard !mine.isEmpty else { return false }
        return siblings.contains { Self.isNewer(Self.version(in: $0.lastPathComponent), than: mine) }
    }

    /// The first run of digits and dots that stands on its own in a name: "26.1" → [26, 1].
    static func version(in name: String) -> [Int] {
        for word in name.split(separator: " ") {
            let numbers = word.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            if !numbers.isEmpty, numbers.allSatisfy({ $0 != nil }) { return numbers.compactMap { $0 } }
        }
        return []
    }

    static func isNewer(_ a: [Int], than b: [Int]) -> Bool {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// A Colima profile keeps the process id of its host agent in `ha.pid` while it runs.
    private func colimaIsStopped(_ path: String) -> Bool {
        guard Self.exists(path + "/lima.yaml") else { return false }
        let pidFile = path + "/ha.pid"
        guard Self.exists(pidFile) else { return true }
        // A pid file that cannot be read says nothing: leave the profile alone.
        guard let text = try? String(contentsOfFile: pidFile, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0
        else { return false }
        if kill(pid, 0) == 0 { return false }
        // No such process: the file was left behind by a profile that has stopped.
        return errno == ESRCH
    }

    // MARK: - Paths

    /// The names that lead from home to `url`, or nil if it is not below home.
    private func belowHome(_ url: URL) -> [String]? {
        let path = url.standardizedFileURL.path
        if path == homePath { return [] }
        guard path.hasPrefix(homePath + "/") else { return nil }
        return path.dropFirst(homePath.count + 1).split(separator: "/").map(String.init)
    }

    private static func exists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    private static func date(_ ts: timespec) -> Date {
        Date(timeIntervalSince1970: Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000)
    }
}
