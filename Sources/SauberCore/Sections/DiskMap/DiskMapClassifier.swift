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
/// The lines in state "keep" are exceptions inside a place that is otherwise clearable.
/// Nothing is ever removed on the strength of this table: the map only shows.
public struct DiskMapPattern: Sendable, Identifiable, Equatable {
    /// Where the pattern looks.
    public enum Place: Sendable, Equatable {
        /// A folder at a fixed place below home: "Library/Caches". A "*" stands for any run
        /// of characters within one name.
        case home(String)
        /// A folder with one of these names inside a project: one of the `beside` files is
        /// next to it ("*.xcodeproj" stands for any Xcode project), and there is proof that
        /// a tool made it.
        case projectFolder(names: [String], beside: [String], proof: Proof)
        /// A file with one of these extensions anywhere in Downloads.
        case downloadedFile(extensions: [String])
        /// A file at least as large as the "large file" setting, in the user's own folders.
        case largeFile
    }

    /// What tells a build folder from a folder that happens to be called "build". The
    /// Developer section asks for the same proof before it offers a folder.
    public enum Proof: Sendable, Equatable {
        /// Only a tool uses this name.
        case name
        /// One of these is in the folder.
        case holds([String])
        /// A .gitignore of the project lists the folder.
        case ignored
        /// Either of the two.
        case ignoredOrHolds([String])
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
        /// One of the browser builds Playwright downloaded, by its name.
        case playwrightBuild
        /// A repository is checked out in it, or a browser profile is kept there.
        case holdsOwnThings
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

    /// The numbers of days the reasons speak of. They come from Settings.
    public struct Days: Sendable, Equatable {
        /// A project left alone this long has stale build folders.
        public var build: Int
        /// A simulator not started for this long is old.
        public var simulator: Int
        /// An installer not opened for this long is worth a look.
        public var installer: Int
        /// A large file not opened or changed for this long is old.
        public var oldFile: Int

        public init(build: Int, simulator: Int, installer: Int, oldFile: Int) {
            self.build = build
            self.simulator = simulator
            self.installer = installer
            self.oldFile = oldFile
        }

        public init(_ settings: SauberSettings) {
            self.init(
                build: settings.staleBuildFolderDays, simulator: settings.staleSimulatorDays,
                installer: DiskMapClassifier.installerAgeDays, oldFile: settings.oldFileMinimumDays)
        }
    }

    /// The table as it reads with the settings nobody has changed.
    public static let all: [DiskMapPattern] = table(Days(SauberSettings()))

    /// The table. The reasons name the days from Settings. Where two patterns match the same
    /// folder, the one for the deeper path wins, and of two for the same path the one that
    /// names it in full, then the earlier one.
    public static func table(_ days: Days) -> [DiskMapPattern] { [
        // System Junk: what apps write and rebuild on their own.
        DiskMapPattern(
            "logs", .home("Library/Logs"), .always, .safe, .systemJunk,
            L("Logs record what apps did. Apps start new ones the next time they run.")),
        DiskMapPattern(
            "caches", .home("Library/Caches"), .always, .safe, .systemJunk,
            L("Caches hold copies of things apps can fetch or work out again. Apps rebuild what they need.")),
        DiskMapPattern(
            "safari-cache", .home("Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"), .always, .safe,
            .systemJunk, L("Copies of pages Safari kept to load sites faster. Sites load from the network once, then are cached again.")),
        DiskMapPattern(
            "zoom-updates", .home("Library/Application Support/zoom.us/AutoUpdater"), .always, .safe, .systemJunk,
            L("Files Zoom downloaded to update itself. It downloads them again if it needs them.")),

        // Developer: package caches. Each tool downloads its packages again.
        DiskMapPattern(
            "gradle-caches", .home(".gradle/caches"), .always, .safe, .developer,
            L("Packages Gradle downloaded. The next build downloads them again.")),
        DiskMapPattern(
            "uv-cache", .home(".cache/uv"), .always, .safe, .developer,
            L("Packages uv downloaded. uv fetches them again when a project asks for them.")),
        DiskMapPattern(
            "go-build-cache", .home("Library/Caches/go-build"), .always, .safe, .developer,
            L("Go's build cache. The next build fills it again.")),
        DiskMapPattern(
            "cocoapods-cache", .home("Library/Caches/CocoaPods"), .always, .safe, .developer,
            L("Pods CocoaPods downloaded. The next install downloads them again.")),
        DiskMapPattern(
            DiskMapClassifier.pnpmStore, .home("Library/pnpm/store"), .always, .safe, .developer,
            L("Packages pnpm downloaded that no project links to. pnpm downloads them again if one does.")),
        DiskMapPattern(
            "playwright-browsers", .home("Library/Caches/ms-playwright/*"), .playwrightBuild, .safe, .developer,
            L("Browsers Playwright downloaded for tests. It downloads them again when a test needs them.")),
        DiskMapPattern(
            "npm-cache", .home(".npm/_cacache"), .always, .safe, .developer,
            L("Packages npm downloaded. The next install downloads them again.")),
        DiskMapPattern(
            "yarn-cache", .home("Library/Caches/Yarn"), .always, .safe, .developer,
            L("Packages Yarn downloaded. The next install downloads them again.")),
        DiskMapPattern(
            "bun-cache", .home(".bun/install/cache"), .always, .safe, .developer,
            L("Packages Bun downloaded. The next install downloads them again.")),
        DiskMapPattern(
            "cargo-registry", .home(".cargo/registry/cache"), .always, .safe, .developer,
            L("Crates Cargo downloaded. The next build downloads them again.")),

        // Developer: Xcode.
        DiskMapPattern(
            "derived-data", .home("Library/Developer/Xcode/DerivedData"), .always, .safe, .developer,
            L("Build products and indexes. Xcode makes them again when you open a project.")),
        DiskMapPattern(
            "old-simulators", .home("Library/Developer/CoreSimulator/Devices/*"), .simulatorUnused, .safe, .developer,
            L("A simulator that has not been started for \(days.simulator) days. Xcode can create it again.")),
        DiskMapPattern(
            "old-device-support", .home("Library/Developer/Xcode/* DeviceSupport/*"), .olderVersion, .safe, .developer,
            L("Symbols for an older system version. Xcode copies them again when a device with that version is connected.")),

        // Developer: build folders, by how long the project has been left alone.
        buildFolder("build-target", ["target"], beside: ["Cargo.toml"],
                    .holds(["CACHEDIR.TAG", ".rustc_info.json", "debug", "release"]), days),
        buildFolder("build-maven", ["target"], beside: ["pom.xml"],
                    .ignoredOrHolds(["classes", "maven-status", "generated-sources", "test-classes", "maven-archiver"]), days),
        DiskMapPattern(
            "build-node-modules", .projectFolder(names: ["node_modules"], beside: ["package.json"], proof: .name),
            .projectUntouched, .safe, .developer,
            L("Packages of a project that has not changed for \(days.build) days. The next install downloads them again."),
            freshReason: L("Packages of a project you worked on in the last \(days.build) days. They can be installed again, but that takes a while.")),
        buildFolder("build-web", [".next", ".nuxt"], beside: ["package.json"], .name, days),
        // Beside a package.json, "build" and "dist" are as often source as output.
        buildFolder("build-output", ["build", "dist"], beside: ["package.json"], .ignored, days),
        buildFolder("build-gradle", ["build"], beside: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"],
                    .ignoredOrHolds(["intermediates", "outputs", "tmp", "generated", "classes", "libs", "kotlin", "reports", "test-results"]), days),
        buildFolder("build-gradle-state", [".gradle"],
                    beside: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"], .name, days),
        buildFolder("build-swift", [".build"], beside: ["Package.swift"], .name, days),
        buildFolder("build-xcode", ["build"], beside: ["*.xcodeproj"], .ignoredOrHolds(["XCBuildData", "Intermediates.noindex"]), days),
        buildFolder("build-cmake", ["build"], beside: ["CMakeLists.txt"], .holds(["CMakeCache.txt"]), days),
        // Without a list of what was in it, an environment cannot be made again.
        DiskMapPattern(
            "build-venv",
            .projectFolder(names: [".venv", "venv"], beside: ["pyproject.toml", "requirements.txt"], proof: .holds(["pyvenv.cfg"])),
            .projectUntouched, .safe, .developer,
            L("The Python environment of a project that has not changed for \(days.build) days. It can be created again from the project's requirements."),
            freshReason: L("The Python environment of a project you worked on in the last \(days.build) days. It can be created again, but that takes a while.")),

        // Developer: containers. A stopped profile's disk holds its images and volumes.
        DiskMapPattern(
            "colima-stopped", .home(".colima/_lima/colima*"), .colimaStopped, .review, .developer,
            L("A Colima profile that is not running. Its disk holds that profile's images, containers and volumes.")),
        DiskMapPattern(
            "colima-disk", .home(".colima/_lima/_disks/*"), .colimaDiskDetached, .review, .developer,
            L("The data disk of a Colima profile that is not running. It holds that profile's images, containers and volumes.")),
        // Where newer setups keep the same folders.
        DiskMapPattern(
            "colima-stopped-config", .home(".config/colima/_lima/colima*"), .colimaStopped, .review, .developer,
            L("A Colima profile that is not running. Its disk holds that profile's images, containers and volumes.")),
        DiskMapPattern(
            "colima-disk-config", .home(".config/colima/_lima/_disks/*"), .colimaDiskDetached, .review, .developer,
            L("The data disk of a Colima profile that is not running. It holds that profile's images, containers and volumes.")),

        // Developer: AI tools. Only folders without conversations, settings or sign-ins are
        // safe; the tokens beside the models are kept.
        models("model-hub", ".cache/huggingface/hub"),
        models("model-chunks", ".cache/huggingface/xet"),
        models("model-ollama", ".ollama/models"),
        models("model-lmstudio", ".lmstudio/models"),
        sessions("claude-sessions", ".claude/projects"),
        DiskMapPattern(
            "claude-file-history", .home(".claude/file-history"), .always, .review, .developer,
            L("Earlier versions of files an AI coding tool changed. Only you can tell whether you still need them.")),
        sessions("claude-todos", ".claude/todos"),
        sessions("codex-sessions", ".codex/sessions"),
        sessions("codex-archived-sessions", ".codex/archived_sessions"),
        sessions("gemini-sessions", ".gemini/tmp"),
        sessions("gemini-history", ".gemini/history"),
        sessions("antigravity-conversations", ".gemini/antigravity/conversations"),
        sessions("antigravity-brain", ".gemini/antigravity/brain"),
        sessions("antigravity-cli-conversations", ".gemini/antigravity-cli/conversations"),
        sessions("antigravity-cli-brain", ".gemini/antigravity-cli/brain"),
        agentLogs("claude-debug", ".claude/debug"),
        agentLogs("codex-log", ".codex/log"),
        agentLogs("copilot-logs", ".copilot/logs"),
        agentLogs("opencode-log", ".local/share/opencode/log"),
        agentDownloads("codex-runtimes", ".cache/codex-runtimes"),
        agentDownloads("claude-downloads", ".cache/claude"),
        agentDownloads("antigravity-downloads", ".cache/antigravity"),
        agentDownloads("opencode-downloads", ".cache/opencode"),

        // Large & Old Files: the user's own files. Only they can tell.
        DiskMapPattern(
            "old-installers", .downloadedFile(extensions: ["dmg", "pkg", "mpkg", "iso", "xip", "ipsw"]),
            .installerUnused, .review, .largeFiles,
            L("An installer you have not opened for \(days.installer) days. It can usually be downloaded again.")),
        DiskMapPattern(
            "large-old-files", .largeFile, .fileUnused, .review, .largeFiles,
            largeFileReason(days.oldFile)),
    ] + kept }

    /// A whole number of years reads as years, anything else as days.
    private static func largeFileReason(_ days: Int) -> String {
        if days == 365 { return L("A large file you have not opened or changed for a year.") }
        if days >= 365, days % 365 == 0 { return L("A large file you have not opened or changed for \(days / 365) years.") }
        return L("A large file you have not opened or changed for \(days) days.")
    }

    // MARK: Kept inside places that are otherwise safe

    /// Folders in ~/Library/Caches that System Junk leaves alone, because they hold more than
    /// a cache or belong to a system service that may be using them, and folders below home
    /// that a tool fills and Sauber leaves to that tool.
    private static let kept: [DiskMapPattern] = {
        let system = L("A system service keeps working files here, so Sauber leaves it to macOS.")
        let more = L("This holds more than a cache, such as local history, installed programs or files that still have to be uploaded, so Sauber leaves it alone.")
        let tool = L("Packages a tool installed for your projects. Sauber leaves them to that tool.")
        func keep(_ path: String, _ reason: String) -> DiskMapPattern {
            DiskMapPattern("keep:" + path, .home(path), .always, .keep, nil, reason)
        }
        // Plain caches of apps the user opens and closes, among the many of the system.
        let appleApps = [
            "com.apple.Safari", "com.apple.helpd", "com.apple.python", "com.apple.Music", "com.apple.TV", "com.apple.podcasts",
            "com.apple.Maps", "com.apple.iBooksX", "com.apple.news",
        ].map {
            DiskMapPattern(
                "caches:" + $0, .home("Library/Caches/" + $0), .always, .safe, .systemJunk,
                L("The cache of an app that came with your Mac. The app rebuilds what it needs."))
        }
        let services = [
            "com.apple.*", "CloudKit", "FamilyCircle", "familycircled", "GameKit", "GeoServices", "PassKit", "TemporaryItems",
            "Metadata", "askpermissiond", "ckkeyrolld", "storeassetd", "storedownloadd", "SiriTTS", ".*",
        ].map { keep("Library/Caches/" + $0, system) }
        let holdingMore = [
            "JetBrains", "com.jetbrains.*", "com.google.android.studio", "AndroidStudio*", "Google/AndroidStudio*", "pypoetry",
            "deno", "Cypress", "ms-playwright-go", "rclone", "bazel",
        ].map { keep("Library/Caches/" + $0, more) }
        // Playwright keeps the profiles of its command and of its MCP server here. Only the
        // browser builds in "ms-playwright", which have a pattern of their own, can go.
        let profiles = L("Playwright keeps browser profiles with sign-ins here. Nothing brings those back, so Sauber leaves them alone.")
        let playwright = ["ms-playwright", "ms-playwright-mcp"].map { keep("Library/Caches/" + $0, profiles) }
        // Last, so that it only speaks of folders nothing else names.
        let ownThings = DiskMapPattern(
            "keep:own-things", .home("Library/Caches/*"), .holdsOwnThings, .keep, nil,
            L("This holds a source code repository or a browser profile with sign-ins, so Sauber leaves it alone."))
        let own = [keep("Library/Caches/" + AppInfo.bundleID, L("Sauber's own files.")), keep("Library/Caches/" + AppInfo.name, L("Sauber's own files."))]
        let tools = ["go/pkg", "miniconda3", "anaconda3", "miniforge3", "mambaforge"].map { keep($0, tool) }
        return appleApps + services + holdingMore + playwright + own + tools + [ownThings]
    }()

    // MARK: Lines that differ in one word

    private static func buildFolder(_ id: String, _ names: [String], beside: [String], _ proof: Proof, _ days: Days) -> DiskMapPattern {
        DiskMapPattern(
            id, .projectFolder(names: names, beside: beside, proof: proof), .projectUntouched, .safe, .developer,
            L("A build folder in a project that has not changed for \(days.build) days. The next build makes it again."),
            freshReason: L("A build folder in a project you worked on in the last \(days.build) days. It can be rebuilt, but the next build takes longer."))
    }

    private static func models(_ id: String, _ path: String) -> DiskMapPattern {
        DiskMapPattern(
            id, .home(path), .always, .review, .developer,
            L("Models you downloaded, made or imported. Only the downloaded ones can be fetched again, and that takes a while."))
    }

    private static func sessions(_ id: String, _ path: String) -> DiskMapPattern {
        DiskMapPattern(
            id, .home(path), .always, .review, .developer,
            L("The history of your sessions with an AI coding tool. Only you can tell whether you still need it."))
    }

    private static func agentLogs(_ id: String, _ path: String) -> DiskMapPattern {
        DiskMapPattern(
            id, .home(path), .always, .safe, .developer,
            L("Logs of an AI coding tool. It starts new ones the next time it runs."))
    }

    private static func agentDownloads(_ id: String, _ path: String) -> DiskMapPattern {
        DiskMapPattern(
            id, .home(path), .always, .safe, .developer,
            L("Files an AI coding tool downloaded for itself. It downloads them again when it needs them."))
    }
}

/// What the classifier says about a folder while a scan walks past it.
enum DiskMapRuling: Sendable, Equatable {
    /// Decided: everything inside is in this state unless a deeper pattern says otherwise.
    case fixed(DiskMapVerdict)
    /// A build folder. Whether it is stale is known only once the project around it has been
    /// read to the end, so the scan decides when it leaves the project.
    case byProjectAge(DiskMapWaiting)
}

/// A build folder whose state depends on when its project was last worked on.
struct DiskMapWaiting: Sendable, Equatable {
    /// The outermost project folder it is in.
    var project: String
    /// The pattern that recognised it.
    var pattern: String
    var section: SectionID?
}

/// Decides which state a folder or a file is in, from the table of patterns.
///
/// It only reads, and it is unsure in one direction only: anything it cannot check stays
/// "keep". A folder that the cleaning engine would refuse to touch is never called safe.
public struct DiskMapClassifier: Sendable {
    /// The pattern for pnpm's store. A file a project uses has a second name there, and
    /// `pnpm store prune` keeps it, so only files with one name are clearable.
    static let pnpmStore = "pnpm-store"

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
        /// Inside an app, a library or another folder that Finder shows as one file, or a
        /// folder a tool keeps for itself. Neither build folders nor files are judged there.
        var inPackage = false
        /// Inside a hidden folder of the user's own folders, such as ".git" or ".worktrees".
        /// Its files are a tool's, however large and old they are.
        var inHidden = false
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
    /// The folders Settings names to search for projects, as full paths.
    private let projectFolders: [String]
    private let wholeHomeIsProjects: Bool
    /// A project that changed after this is still being worked on.
    let staleCutoff: Date
    private let simulatorCutoff: Date
    private let installerCutoff: Date
    private let oldFileCutoff: Date

    /// Folders that Finder shows as one file. Nothing inside them is judged on its own.
    private static let packageExtensions: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "kext", "xpc", "component", "saver", "prefpane", "qlgenerator",
        "mdimporter", "xcarchive", "xcodeproj", "xcworkspace", "xcassets", "playground", "dsym", "lproj", "docset",
        "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary", "lrlibrary", "lrdata", "musiclibrary",
        "tvlibrary", "imovielibrary", "fcpbundle", "theater", "logicx", "band", "garageband", "dvdmedia", "screenflow",
        "rtfd", "pages", "numbers", "key", "scriv", "download", "sparsebundle", "vmwarevm", "pvm", "parallels", "utm",
    ]

    /// Folders that version control, editors and package managers fill in a project. What is
    /// in them is not judged, and a change in one does not mean the project was worked on.
    private static let toolFolders: Set<String> = [
        ".git", ".hg", ".svn", ".jj", "Pods", "Carthage", "bower_components", "__pycache__", "site-packages", ".cache", ".idea",
        ".vscode", ".vs", ".tox", ".nox", ".mypy_cache", ".pytest_cache", ".ruff_cache", ".dart_tool", ".swiftpm", ".bundle",
        ".terraform", ".yarn", ".pnpm-store", ".npm", ".cargo", ".rustup", ".m2", ".turbo", ".parcel-cache", ".svelte-kit",
        ".angular", ".expo", ".direnv", ".devenv", ".stack-work", ".ipynb_checkpoints",
    ]

    /// Folders of home that hold media, where build folders are not looked for.
    private static let withoutProjects: Set<String> = ["movies", "music", "pictures", "public"]

    /// The files that mark a folder as a project.
    private static let projectMarkers = [
        ".git", "Cargo.toml", "pom.xml", "package.json", "pyproject.toml", "requirements.txt", "build.gradle", "build.gradle.kts",
        "settings.gradle", "settings.gradle.kts", "Package.swift", "CMakeLists.txt", "*.xcodeproj",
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

        let patterns = DiskMapPattern.table(DiskMapPattern.Days(settings))
        self.patterns = patterns

        // Mac disks ignore case by default, so names are compared in lower case: a folder
        // excluded as "~/projects" is the one Finder shows as "Projects".
        var trie = [TrieNode()]
        /// The trie node for a path below home, made on the way if it is not there yet.
        func insert(_ components: [String]) -> Int {
            var at = 0
            for name in components.map({ $0.lowercased() }) {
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
            if full.lowercased() == home.lowercased() { return [] }
            guard full.lowercased().hasPrefix(home.lowercased() + "/") else { return nil }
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
        self.projectFolders = wholeHome ? [] : settings.projectFolders.map { env.expand($0).standardizedFileURL.path }
    }

    // MARK: - One path

    /// The verdict for one folder or file, worked out from scratch. Nil means "keep".
    /// For a build folder this reads the project around it to find out how old it is.
    public func verdict(for url: URL) -> DiskMapVerdict? {
        guard let parts = belowHome(url), !parts.isEmpty else { return nil }
        if FSScan.isFolder(url) { return start(at: url).verdict }
        // A file takes the verdict of the folder it is in, or is judged on its own.
        let above = start(at: url.standardizedFileURL.deletingLastPathComponent())
        if above.cursor.excluded { return nil }
        let path = url.standardizedFileURL.path
        var st = stat()
        let found = lstat(path, &st) == 0
        if let verdict = above.verdict { return applies(verdict, links: found ? Int(st.st_nlink) : 1) ? verdict : nil }
        guard found, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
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
            path += "/" + name
            cursor = step(cursor, into: name)
            if cursor.excluded {
                // What the user excluded is kept, whatever the folders above it are.
                verdict = nil
                continue
            }
            switch ruling(cursor, path: path, name: name, inherited: verdict != nil) {
            case .fixed(let v): verdict = v
            case .byProjectAge(let waiting): verdict = self.verdict(waiting, stale: projectIsStale(waiting.project))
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
        let lower = cursor.nodes.isEmpty ? "" : name.lowercased()
        if cursor.zone == .home {
            // Library, hidden folders and ~/Applications belong to programs. The rest is the
            // user's own: only there do folder names and file ages mean anything.
            let own = !(lower == "library" || lower == "applications" || name.hasPrefix("."))
            next.zone = own ? .user : .apps
            next.inDownloads = lower == "downloads"
            next.inProjects = own && wholeHomeIsProjects && !Self.withoutProjects.contains(lower)
        } else if cursor.zone == .user, name.hasPrefix(".") {
            next.inHidden = true
        }
        // Past every pattern there is nothing more to look up.
        if !cursor.nodes.isEmpty {
            var nodes: [Int] = []
            for at in cursor.nodes {
                let node = trie[at]
                if let exact = node.exact[lower] { nodes.append(exact) }
                for glob in node.globs
                where lower.count >= glob.prefix.count + glob.suffix.count && lower.hasPrefix(glob.prefix) && lower.hasSuffix(glob.suffix) {
                    nodes.append(glob.node)
                }
            }
            next.nodes = nodes
            for at in nodes {
                if trie[at].excluded { next.excluded = true }
                if trie[at].projectRoot { next.inProjects = true }
            }
        }
        if next.zone == .user, Self.toolFolders.contains(name) { next.inPackage = true }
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
                // "Keep" needs no permission; anything else is only said of a place the engine
                // would agree to clear.
                guard patterns[i].state == .keep || safety.isSafe(URL(fileURLWithPath: path), method: .deleteContents)
                else { return nil }
                return .fixed(verdict(patterns[i]))
            }
        }
        guard !inherited, cursor.inProjects, !cursor.inPackage, let candidates = named[name] else { return nil }
        let parent = (path as NSString).deletingLastPathComponent
        // A stray package.json in the home folder does not make home a project.
        guard parent != homePath else { return nil }
        for i in candidates where isMade(patterns[i], folder: path, parent: parent) {
            let p = patterns[i]
            guard safety.isSafe(URL(fileURLWithPath: path), method: .deleteContents) else { return nil }
            if BuildFolderFinder.holdsRepository(URL(fileURLWithPath: path)) {
                return .fixed(DiskMapVerdict(
                    state: .keep, section: nil, reason: L("A source code repository is checked out in this build folder, so Sauber leaves it alone."),
                    pattern: p.id))
            }
            // "Everything" in the Developer settings selects build folders whatever their age.
            if settings.developerScope == .everything {
                return .fixed(DiskMapVerdict(
                    state: p.state, section: p.section, reason: L("A build folder. The next build makes it again."), pattern: p.id))
            }
            return .byProjectAge(DiskMapWaiting(project: project(around: parent), pattern: p.id, section: p.section))
        }
        return nil
    }

    /// The verdict on a build folder once its project has been dated.
    func verdict(_ waiting: DiskMapWaiting, stale: Bool) -> DiskMapVerdict {
        DiskMapVerdict(
            state: stale ? .safe : .review, section: waiting.section, reason: reason(waiting.pattern, stale: stale) ?? "",
            pattern: waiting.pattern)
    }

    /// What a build-folder pattern says about a stale folder, or about one in use.
    func reason(_ pattern: String, stale: Bool) -> String? {
        patterns.first { $0.id == pattern }.map { stale ? $0.reason : $0.freshReason ?? $0.reason }
    }

    /// Whether what holds for a folder holds for a file in it that has `links` names.
    func applies(_ verdict: DiskMapVerdict, links: Int) -> Bool {
        verdict.pattern != Self.pnpmStore || links < 2
    }

    /// The verdict for a file in a folder whose cursor is `cursor`, when the folders above
    /// have none. Only the user's own folders are looked at.
    func fileVerdict(
        _ cursor: Cursor, path: String, bytes: Int64, modified: Date, accessed: Date, created: Date
    ) -> DiskMapVerdict? {
        guard cursor.zone == .user, !cursor.excluded, !cursor.inPackage, !cursor.inHidden else { return nil }
        let large = bytes >= settings.largeFileMinimumBytes
        guard large || cursor.inDownloads else { return nil }
        let lastUsed = max(modified, accessed, created)
        if cursor.inDownloads, lastUsed < installerCutoff {
            let ext = (path as NSString).pathExtension.lowercased()
            if !DiskMapEntry.lastName(path).hasPrefix("."), let i = installers[ext], safety.isSafe(URL(fileURLWithPath: path), method: .trash) {
                return verdict(patterns[i])
            }
        }
        if large, let i = largeFile, lastUsed < oldFileCutoff, !DiskMapEntry.lastName(path).hasPrefix("."), safety.isSafe(URL(fileURLWithPath: path), method: .trash) {
            return verdict(patterns[i])
        }
        return nil
    }

    // MARK: - How old a project is

    /// What a folder inside a project says about when the project was last worked on.
    enum Activity: Sendable { case everything, ownDateOnly, nothing }

    /// A repository's own folder counts by its own date, other tools' folders not at all.
    func activity(ofFolder name: String) -> Activity {
        if name == ".git" { return .ownDateOnly }
        return Self.toolFolders.contains(name) ? .nothing : .everything
    }

    /// The same for a file: Finder writes .DS_Store when a folder is only looked at.
    static func isActivity(fileAt path: String) -> Bool {
        !path.hasSuffix("/.DS_Store")
    }

    /// The outermost project folder that `folder` is in, or `folder` itself. A package in a
    /// larger repository counts as in use while any part of the repository is.
    func project(around folder: String) -> String {
        var outermost = folder
        var at = folder
        let limit = projectFolders.filter { folder == $0 || folder.hasPrefix($0 + "/") }.min { $0.count < $1.count }
        while at.hasPrefix(homePath + "/") {
            if Self.projectMarkers.contains(where: { Self.has($0, in: at) }) { outermost = at }
            if at == limit { break }
            at = (at as NSString).deletingLastPathComponent
        }
        return outermost
    }

    /// Whether nothing in a project has changed since the cut-off. A build or an install is
    /// work too: build folders count by their own date and the dates of what is directly in
    /// them. A project without any date counts as in use.
    func projectIsStale(_ project: String) -> Bool {
        var newest: Date?
        var buildFolder: (path: String, depth: Int)?
        FSScan.walk(URL(fileURLWithPath: project)) { e in
            // The project folder's own date also changes when something is only tidied away.
            guard e.depth > 0 else { return .proceed }
            var step = FSWalkStep.proceed
            switch e.kind {
            case .folder:
                if let b = buildFolder, e.depth > b.depth, e.path.hasPrefix(b.path + "/") {
                    step = .skipChildren
                } else if isBuildFolder(e.path) {
                    buildFolder = (e.path, e.depth)
                } else {
                    switch activity(ofFolder: e.name) {
                    case .everything: break
                    case .ownDateOnly: step = .skipChildren
                    case .nothing: return .skipChildren
                    }
                }
            case .file:
                guard Self.isActivity(fileAt: e.path) else { return .proceed }
            case .symlink, .other, .unreadable:
                return .proceed
            }
            newest = max(newest ?? e.modified, e.modified)
            // One recent change settles it.
            return e.modified >= staleCutoff ? .stop : step
        }
        return newest.map { $0 < staleCutoff } ?? false
    }

    // MARK: - Tests

    private func verdict(_ p: DiskMapPattern) -> DiskMapVerdict {
        DiskMapVerdict(state: p.state, section: p.section, reason: p.reason, pattern: p.id)
    }

    /// Whether a folder has a build folder's name and the proof that it is one.
    private func isBuildFolder(_ path: String) -> Bool {
        guard let candidates = named[DiskMapEntry.lastName(path)] else { return false }
        let parent = (path as NSString).deletingLastPathComponent
        return candidates.contains { isMade(patterns[$0], folder: path, parent: parent) }
    }

    /// Whether a build-folder pattern fits the folder at `folder`: its project file is there,
    /// and so is the proof that a tool made the folder.
    private func isMade(_ p: DiskMapPattern, folder: String, parent: String) -> Bool {
        guard case .projectFolder(_, let beside, let proof) = p.place, beside.contains(where: { Self.has($0, in: parent) })
        else { return false }
        func holds(_ names: [String]) -> Bool { names.contains { Self.exists(folder + "/" + $0) } }
        switch proof {
        case .name: return true
        case .holds(let names): return holds(names)
        case .ignored: return DiskMapIgnoreFile.ignores(folder: folder, below: homePath)
        case .ignoredOrHolds(let names): return holds(names) || DiskMapIgnoreFile.ignores(folder: folder, below: homePath)
        }
    }

    /// Whether a folder holds a file with this name. "*.xcodeproj" is any name that ends so.
    private static func has(_ name: String, in folder: String) -> Bool {
        guard name.hasPrefix("*") else { return exists(folder + "/" + name) }
        let ending = String(name.dropFirst())
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).contains { $0.hasSuffix(ending) }
    }

    private func passes(_ p: DiskMapPattern, path: String) -> Bool {
        switch p.test {
        case .always: true
        case .simulatorUnused: simulatorIsUnused(path)
        case .olderVersion: hasNewerSibling(path)
        case .colimaStopped: colimaIsStopped(path)
        case .colimaDiskDetached: Self.exists(path + "/datadisk") && !Self.exists(path + "/in_use_by")
        case .playwrightBuild: PlaywrightBuilds.isBuild((path as NSString).lastPathComponent)
        case .holdsOwnThings:
            SystemJunkScanner.reasonToKeep(URL(fileURLWithPath: path), kind: .appCaches) != nil
        // These belong to build folders and files, which are judged elsewhere.
        case .projectUntouched, .installerUnused, .fileUnused: false
        }
    }

    /// A simulator's `device.plist` says when it was last started. Only one that is shut
    /// down is judged; one that was never started counts from the day it was made.
    private func simulatorIsUnused(_ path: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: path + "/device.plist"),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        // 1 is "shut down", 3 is "booted"; the others are on the way from one to the other.
        guard plist["state"] as? Int == 1 else { return false }
        if let last = ["lastBootedAt", "lastUsedAt"].compactMap({ plist[$0] as? Date }).max() { return last < simulatorCutoff }
        var st = stat()
        return lstat(path, &st) == 0 && Self.date(st.st_birthtimespec) < simulatorCutoff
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
