import Foundation

/// Decides whether a file or folder in ~/Library belongs to an app.
///
/// The rule is exact names only. A folder belongs to an app when it is named exactly after
/// the app's bundle ID or exactly after the app. "com.foo.app2" never belongs to
/// "com.foo.app", and "Notesnook" never belongs to "Notes". Missing a folder costs a few
/// megabytes; taking the wrong one costs somebody's data.
public enum AppMatch {
    /// Whether files may be matched by this bundle ID at all. An app may call itself
    /// anything; one whose ID is just "Google" does not get the folder every Google app shares.
    static func isUsable(_ bundleID: String) -> Bool {
        !bundleID.isEmpty && !sharedNames.contains(bundleID.lowercased())
    }

    /// `name` is the bundle ID itself, whatever the case of the letters.
    public static func isID(_ name: String, _ bundleID: String) -> Bool {
        isUsable(bundleID) && name.caseInsensitiveCompare(bundleID) == .orderedSame
    }

    /// `name` is the bundle ID followed by exactly this ending: "com.foo.app.plist".
    public static func isID(_ name: String, _ bundleID: String, suffix: String) -> Bool {
        isUsable(bundleID) && name.caseInsensitiveCompare(bundleID + suffix) == .orderedSame
    }

    /// A per-machine preference file: "com.foo.app.<hardware UUID>.plist".
    public static func isByHostPreference(_ name: String, _ bundleID: String) -> Bool {
        let lower = name.lowercased(), prefix = bundleID.lowercased() + "."
        guard !bundleID.isEmpty, lower.hasPrefix(prefix), lower.hasSuffix(".plist") else { return false }
        let middle = lower.dropFirst(prefix.count).dropLast(".plist".count)
        return middle.count >= 12 && middle.allSatisfy { $0.isHexDigit || $0 == "-" }
    }

    /// A launch agent belongs to an app when its label is the bundle ID or starts with the
    /// bundle ID and a dot: "com.foo.app.helper" belongs to "com.foo.app", "com.foo.app2" does not.
    public static func labelBelongs(_ label: String, to bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        let l = label.lowercased(), id = bundleID.lowercased()
        // An ID of one word ("com") says too little to claim everything that starts with it.
        return l == id || (id.contains(".") && l.hasPrefix(id + "."))
    }

    /// `name` is exactly the app's name. Names that macOS or a whole vendor uses for a
    /// shared folder never count.
    public static func isName(_ name: String, _ appName: String) -> Bool {
        guard appName.count >= 2, !sharedNames.contains(appName.lowercased()) else { return false }
        // An app that calls itself "com.other.app" does not get the other app's folder.
        guard !LeftoverFinder.isReverseDNS(appName.lowercased()) else { return false }
        return name.caseInsensitiveCompare(appName) == .orderedSame
    }

    /// A folder of the user's own documents that an app keeps beside the others in ~/Movies,
    /// ~/Music, ~/Pictures or ~/Documents: "GarageBand", "iMovie Library.imovielibrary".
    /// A file that merely starts with the app's name ("Notes.txt") is not one.
    public static func isUserLibrary(_ name: String, appName: String) -> Bool {
        guard appName.count >= 2, !sharedNames.contains(appName.lowercased()) else { return false }
        if name.caseInsensitiveCompare(appName) == .orderedSame { return true }
        let base = (name as NSString).pathExtension.isEmpty ? name : (name as NSString).deletingPathExtension
        for ending in [" Library", " Projects", " Theater"] where base.caseInsensitiveCompare(appName + ending) == .orderedSame {
            return true
        }
        return false
    }

    /// Folder names that several apps or macOS itself share. An app that happens to have
    /// one of these names gets no folder by name.
    static let sharedNames: Set<String> = [
        "apple", "google", "microsoft", "adobe", "mozilla", "jetbrains", "homebrew", "addressbook",
        "callhistorydb", "callhistorytransactions", "clouddocs", "crashreporter", "diskimages",
        "fileprovider", "knowledge", "icloud", "dock", "mobilesync", "syncservices", "diagnosticreports",
        "coresimulator", "animoji", "bravesoftware", "openai", "anthropic", "github", "facetime", "categories",
        "differentialprivacy", "intelligenceflow", "sesstorage", "icdd", "homeenergyd", "locationaccessstored",
        "networkserviceproxy", "videosubscriptionsd", "accessibility", "automator", "instruments", "cef", "go",
        "node", "npm", "python", "java", "oracle", "autodesk", "logitech", "logishrd", "sauber", "caches", "logs", "preferences", "containers", "library",
        "documents", "downloads", "desktop", "movies", "music", "pictures", "public", "applications",
    ]
}

/// The folders of ~/Library that hold apps' files, listed once per scan.
public struct LibraryIndex: Sendable {
    public enum Folder: String, Sendable, CaseIterable {
        case containers = "Library/Containers"
        case support = "Library/Application Support"
        case caches = "Library/Caches"
        case preferences = "Library/Preferences"
        case byHost = "Library/Preferences/ByHost"
        case savedState = "Library/Saved Application State"
        case httpStorages = "Library/HTTPStorages"
        case webKit = "Library/WebKit"
        case logs = "Library/Logs"
        case scripts = "Library/Application Scripts"
    }

    /// Where the system keeps what apps install for every user. Read only when the helper
    /// tool is installed, because only the helper can remove anything there.
    public enum SystemFolder: String, Sendable, CaseIterable {
        case support = "/Library/Application Support"
        case caches = "/Library/Caches"
        case preferences = "/Library/Preferences"
        case logs = "/Library/Logs"
        case helperTools = "/Library/PrivilegedHelperTools"
    }

    public struct Agent: Sendable {
        public var label: String
        public var url: URL
    }

    var entries: [Folder: [URL]] = [:]
    var systemEntries: [SystemFolder: [URL]] = [:]
    /// Launch agents in ~/Library/LaunchAgents, with the label each one declares.
    public var userAgents: [Agent] = []
    /// Launch agents and daemons in /Library.
    public var systemAgents: [Agent] = []
    /// What is directly inside ~/Movies, ~/Music, ~/Pictures and ~/Documents.
    var userFolderEntries: [URL] = []
    /// Folders that exist but could not be listed, as shown paths.
    public var unreadable: [String] = []

    /// - Parameter readGuardedFolders: whether ~/Documents may be listed. macOS asks the
    ///   user before an app without Full Disk Access reads it, so a scan that knows it has
    ///   no access leaves it out.
    public init(env: SystemEnvironment, readGuardedFolders: Bool = true) {
        for folder in Folder.allCases {
            let url = env.home.appendingPathComponent(folder.rawValue)
            guard FSScan.isFolder(url) else { continue }
            if FSScan.isReadable(url) {
                entries[folder] = FSScan.children(url)
            } else {
                unreadable.append(env.display(url))
            }
        }
        for folder in SystemFolder.allCases {
            let url = env.expand(folder.rawValue)
            if FSScan.isFolder(url), FSScan.isReadable(url) { systemEntries[folder] = FSScan.children(url) }
        }
        userAgents = Self.agents(in: env.expand("~/Library/LaunchAgents"))
        systemAgents = Self.agents(in: env.expand("/Library/LaunchAgents")) + Self.agents(in: env.expand("/Library/LaunchDaemons"))
        for name in ["Movies", "Music", "Pictures"] + (readGuardedFolders ? ["Documents"] : []) {
            let url = env.home.appendingPathComponent(name)
            if FSScan.isFolder(url), FSScan.isReadable(url) { userFolderEntries += FSScan.children(url) }
        }
    }

    public func children(_ folder: Folder) -> [URL] { entries[folder] ?? [] }
    public func systemChildren(_ folder: SystemFolder) -> [URL] { systemEntries[folder] ?? [] }

    /// Every label launchd would start, from the user's and the system's folders.
    public var allAgentLabels: [String] { (userAgents + systemAgents).map(\.label) }

    /// The launch agents in a folder. The label is read from the file; a file that cannot
    /// be read is known by its name.
    private static func agents(in folder: URL) -> [Agent] {
        FSScan.children(folder)
            .filter { $0.pathExtension.lowercased() == "plist" && !FSScan.isFolder($0) }
            .map { url in
                var label = url.deletingPathExtension().lastPathComponent
                if let data = try? Data(contentsOf: url),
                   let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                   let declared = plist["Label"] as? String, !declared.isEmpty {
                    label = declared
                }
                return Agent(label: label, url: url)
            }
    }
}

/// Finds everything on the disk that belongs to one app and measures it.
public struct AppFootprint: Sendable {
    public let env: SystemEnvironment
    public let index: LibraryIndex
    /// Paths the user excluded in Settings.
    public let exclusions: [String]
    /// Whether the files in /Library are offered. Only with the helper tool installed.
    public let includeSystem: Bool
    /// Whether other apps' containers may be read. Without Full Disk Access macOS asks the
    /// user about each one, so Sauber leaves them unmeasured instead.
    public let readContainers: Bool

    public init(
        env: SystemEnvironment, index: LibraryIndex, exclusions: [String] = [], includeSystem: Bool = false,
        readContainers: Bool = true
    ) {
        self.env = env
        self.index = index
        self.exclusions = exclusions
        self.includeSystem = includeSystem
        self.readContainers = readContainers
    }

    /// Browsers keep their profile in a folder named after the vendor, which no exact
    /// match would find. These few are written down. A profile holds bookmarks, history
    /// and sign-ins, so it is listed unticked.
    ///
    /// The Firefox editions share one folder, so each of them names it: that is how Sauber
    /// knows to leave it when only one of them goes.
    static let knownProfiles: [String: (profile: [String], caches: [String])] = [
        "com.google.chrome.beta": (["Library/Application Support/Google/Chrome Beta"], ["Library/Caches/Google/Chrome Beta"]),
        "com.google.chrome.dev": (["Library/Application Support/Google/Chrome Dev"], ["Library/Caches/Google/Chrome Dev"]),
        "com.brave.browser.beta": (["Library/Application Support/BraveSoftware/Brave-Browser-Beta"], ["Library/Caches/BraveSoftware/Brave-Browser-Beta"]),
        "com.brave.browser.nightly": (["Library/Application Support/BraveSoftware/Brave-Browser-Nightly"], ["Library/Caches/BraveSoftware/Brave-Browser-Nightly"]),
        "com.microsoft.edgemac.beta": (["Library/Application Support/Microsoft Edge Beta"], ["Library/Caches/Microsoft Edge Beta"]),
        "com.microsoft.edgemac.dev": (["Library/Application Support/Microsoft Edge Dev"], ["Library/Caches/Microsoft Edge Dev"]),
        "com.microsoft.edgemac.canary": (["Library/Application Support/Microsoft Edge Canary"], ["Library/Caches/Microsoft Edge Canary"]),
        "com.operasoftware.opera": (["Library/Application Support/com.operasoftware.Opera"], ["Library/Caches/com.operasoftware.Opera"]),
        "org.chromium.chromium": (["Library/Application Support/Chromium"], ["Library/Caches/Chromium"]),
        "org.mozilla.firefoxdeveloperedition": (["Library/Application Support/Firefox"], ["Library/Caches/Firefox"]),
        "org.mozilla.nightly": (["Library/Application Support/Firefox"], ["Library/Caches/Firefox"]),
        "com.google.chrome": (["Library/Application Support/Google/Chrome"], ["Library/Caches/Google/Chrome"]),
        "com.google.chrome.canary": (["Library/Application Support/Google/Chrome Canary"], ["Library/Caches/Google/Chrome Canary"]),
        "com.brave.browser": (["Library/Application Support/BraveSoftware/Brave-Browser"], ["Library/Caches/BraveSoftware/Brave-Browser"]),
        "com.microsoft.edgemac": (["Library/Application Support/Microsoft Edge"], ["Library/Caches/Microsoft Edge"]),
        "org.mozilla.firefox": (["Library/Application Support/Firefox"], ["Library/Caches/Firefox"]),
        "com.vivaldi.vivaldi": (["Library/Application Support/Vivaldi"], ["Library/Caches/Vivaldi"]),
        "company.thebrowser.browser": (["Library/Application Support/Arc"], ["Library/Caches/Arc"]),
    ]

    /// The parts of an app, the bundle first. Every part is measured.
    public func parts(for app: AppBundleInfo) -> [AppPart] {
        locate(app).compactMap { part($0.kind, $0.paths, app: app) }
    }

    /// What belongs to an app, by name alone: nothing is measured. The scan uses it, and the
    /// cleaner asks again just before removing something. A link is never followed and never
    /// counted as the app's: it may point at something that belongs to someone else.
    public func locate(_ app: AppBundleInfo) -> [(kind: AppPart.Kind, paths: [URL])] {
        let id = app.bundleID
        var found: [(AppPart.Kind, [URL])] = [(.bundle, [app.url])]

        func byID(_ folder: LibraryIndex.Folder, suffix: String = "") -> [URL] {
            index.children(folder).filter { AppMatch.isID($0.lastPathComponent, id, suffix: suffix) }
        }
        func byName(_ folder: LibraryIndex.Folder) -> [URL] {
            index.children(folder).filter { url in
                FSScan.isFolder(url) && app.names.contains { AppMatch.isName(url.lastPathComponent, $0) }
            }
        }

        let known = Self.knownProfiles[id.lowercased()]
        let profile = (known?.profile ?? []).map { env.home.appendingPathComponent($0) }.filter(FSScan.exists)
        let knownCaches = (known?.caches ?? []).map { env.home.appendingPathComponent($0) }.filter(FSScan.exists)
        let taken = Set((profile + knownCaches).map { $0.path.lowercased() })

        found.append((.container, byID(.containers)))
        found.append((.support, unique(byID(.support) + byName(.support)).filter { !taken.contains($0.path.lowercased()) }))
        found.append((.profile, profile))
        found.append((.caches, unique(byID(.caches) + byName(.caches) + knownCaches)))
        found.append((.preferences, unique(
            byID(.preferences, suffix: ".plist")
            + index.children(.byHost).filter { AppMatch.isByHostPreference($0.lastPathComponent, id) })))
        found.append((.savedState, byID(.savedState, suffix: ".savedState")))
        found.append((.webData, unique(byID(.httpStorages) + byID(.httpStorages, suffix: ".binarycookies") + byID(.webKit))))
        found.append((.logs, unique(byID(.logs) + byName(.logs))))
        found.append((.scripts, byID(.scripts)))
        found.append((.launchAgents, index.userAgents.filter { AppMatch.labelBelongs($0.label, to: id) }.map(\.url)))
        if includeSystem { found.append((.system, systemPaths(id))) }

        for url in index.userFolderEntries where app.names.contains(where: { AppMatch.isUserLibrary(url.lastPathComponent, appName: $0) }) {
            found.append((.yourFiles, [url]))
        }
        return found.compactMap { kind, paths in
            let real = paths.filter { kind == .bundle || !FSScan.isSymlink($0) }
            return real.isEmpty ? nil : (kind: kind, paths: real)
        }
    }

    /// What the app installed for every user. Exact bundle ID only: these are removed by
    /// root and do not go to the Trash.
    private func systemPaths(_ id: String) -> [URL] {
        var out: [URL] = []
        out += index.systemChildren(.support).filter { AppMatch.isID($0.lastPathComponent, id) }
        out += index.systemChildren(.caches).filter { AppMatch.isID($0.lastPathComponent, id) }
        out += index.systemChildren(.preferences).filter { AppMatch.isID($0.lastPathComponent, id, suffix: ".plist") }
        out += index.systemChildren(.logs).filter { AppMatch.isID($0.lastPathComponent, id) }
        out += index.systemChildren(.helperTools).filter { AppMatch.labelBelongs($0.lastPathComponent, to: id) }
        out += index.systemAgents.filter { AppMatch.labelBelongs($0.label, to: id) }.map(\.url)
        return unique(out)
    }

    private func part(_ kind: AppPart.Kind, _ paths: [URL], app: AppBundleInfo) -> AppPart? {
        guard let first = paths.first else { return nil }

        var measure = FSMeasure()
        let mayRead = kind != .container || readContainers
        if mayRead { for p in paths { measure.add(FSScan.measure(p)) } }
        let contents = mayRead && (kind == .container || kind == .support) ? Self.look(into: paths) : nil

        var blocked: String?
        if kind != .system {
            let safety = PathSafety(env: env)
            if paths.contains(where: { Self.touchesExclusion($0, exclusions, env) }) {
                blocked = L("Excluded in Settings")
            } else if paths.contains(where: { !safety.isSafe($0, method: .trash) }) {
                blocked = L("Protected. Sauber never removes it")
            } else if let inside = contents?.protected {
                blocked = L("Holds \(inside), which Sauber never removes")
            }
        }
        // An app's data that could be read only in part may hold anything: it stays.
        let wasRead = mayRead && (measure.unreadable == 0 || (measure.files > 0 && contents == nil))
        if blocked == nil, !wasRead {
            blocked = L("Needs Full Disk Access to be read")
        }

        let title: String = switch kind {
        case .bundle: app.url.lastPathComponent
        case .container: L("App data")
        case .support: L("Support files")
        case .profile: L("Profile")
        case .caches: L("Caches")
        case .preferences: L("Preferences")
        case .savedState: L("Saved state")
        case .webData: L("Web data")
        case .logs: L("Logs")
        case .scripts: L("Scripts")
        case .launchAgents: L("Launch agents")
        case .system: L("System files")
        case .yourFiles: first.deletingPathExtension().lastPathComponent
        }

        // The app, single files and the user's own folders show the folder they are in;
        // a folder of the app's own shows itself.
        let evidence: String
        switch kind {
        case .bundle, .preferences, .yourFiles, .launchAgents:
            evidence = env.display(first.deletingLastPathComponent())
        case .system:
            evidence = "/Library"
        default:
            if paths.count == 1 {
                evidence = env.display(first)
            } else {
                let parents = Set(paths.map { $0.deletingLastPathComponent().path })
                evidence = parents.count == 1
                    ? env.display(first.deletingLastPathComponent())
                    : L("\(env.display(first)) and \(paths.count - 1) more")
            }
        }

        // Scripts in this folder are ones the user put there: a sandboxed app cannot write to it.
        let hasDocuments = contents?.documents ?? (kind == .scripts && measure.files > 0)
        let holdsData = kind == .yourFiles || kind == .profile || hasDocuments
        return AppPart(
            id: kind == .yourFiles ? "yourFiles:" + first.path : kind.rawValue,
            kind: kind, title: title, evidence: evidence, paths: paths, bytes: measure.bytes,
            // Files in /Library are deleted by root, not moved to the Trash, so the user
            // ticks them. The same for a folder that could be read only in part. Everything
            // else of the app's own goes with it.
            selected: blocked == nil && !holdsData && kind != .system && (kind == .bundle || measure.unreadable == 0),
            blocked: blocked, changed: contents.map(\.newest) ?? measure.newest, hasDocuments: hasDocuments)
    }

    /// Whether something is at, below or around a path the user excluded. The engine asks the
    /// same question; asking here means such a part is never offered.
    static func touchesExclusion(_ url: URL, _ exclusions: [String], _ env: SystemEnvironment) -> Bool {
        let path = url.standardizedFileURL.path.lowercased()
        return exclusions.contains { raw in
            let ex = env.expand(raw).standardizedFileURL.path.lowercased()
            return path == ex || path.hasPrefix(ex + "/") || ex.hasPrefix(path + "/")
        }
    }

    /// What a folder of an app's data holds besides settings and caches.
    struct Contents {
        /// The name of something of a kind Sauber never removes: a virtual machine, a disk
        /// image of Docker, a photo library.
        var protected: String?
        /// The user's own documents, a database or saved games.
        var documents = false
        /// When the app last wrote to it.
        var newest: Date?
    }

    /// Files that only sit in a folder somebody's data is in: a PostgreSQL or MySQL database,
    /// a Minecraft world, a browser's bookmarks and passwords, a coin wallet.
    static let dataMarkers: Set<String> = [
        "pg_version", "ibdata1", "level.dat", "login data", "places.sqlite", "logins.json", "key4.db", "wallet.dat",
    ]
    /// macOS keeps this file in every container and rewrites it itself, so its date says
    /// nothing about the app.
    static let containerMetadata = ".com.apple.containermanagerd.metadata.plist"

    /// Looks at the names in an app's folders. No file is opened.
    static func look(into folders: [URL]) -> Contents {
        var found = Contents()
        for folder in folders {
            let documents = folder.path + "/Data/Documents/"
            FSScan.walk(folder) { entry in
                let name = entry.name
                if entry.depth > 0, found.protected == nil,
                   PathSafety.protectedExtensions.contains((name as NSString).pathExtension.lowercased()) {
                    found.protected = name
                }
                guard entry.kind == .file, name != containerMetadata else { return .proceed }
                if dataMarkers.contains(name.lowercased()) { found.documents = true }
                if entry.path.hasPrefix(documents) {
                    // Hidden files there are the app's own.
                    let below = entry.path.dropFirst(documents.count).split(separator: "/")
                    if !below.contains(where: { $0.hasPrefix(".") }) { found.documents = true }
                }
                found.newest = max(found.newest ?? entry.modified, entry.modified)
                return .proceed
            }
        }
        return found
    }

    private func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }
}
