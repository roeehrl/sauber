import Foundation

/// A record of what you did that an app keeps: a browser's history, the lists of recently
/// opened things, the Wi-Fi networks the Mac remembers.
public struct PrivacyTrace: Sendable, Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// What the row covers, which is exactly what clearing it removes: "History, cookies, download list".
    public var detail: String
    /// "1,204 sites", "214 entries".
    public var holds: String
    /// Space on disk, where that means something. Nil leaves the column empty.
    public var bytes: Int64?
    /// Files that are removed when the trace is cleared.
    public var files: [URL]
    /// Folders that are emptied and kept.
    public var folders: [URL]
    /// Apps that must be closed first, by bundle ID.
    public var requiresClosedApps: [String]
    /// Sauber can clear it. Never selected without the user asking.
    public var clearable: Bool
    /// Why it cannot be cleared from here, if it cannot.
    public var blocked: String?
    /// Where it is managed instead: a pane of System Settings.
    public var settingsURL: String?
    public var whatHappens: String

    public init(
        id: String, name: String, detail: String, holds: String, bytes: Int64? = nil, files: [URL] = [],
        folders: [URL] = [], requiresClosedApps: [String] = [], clearable: Bool = true, blocked: String? = nil,
        settingsURL: String? = nil, whatHappens: String = ""
    ) {
        self.id = id
        self.name = name
        self.detail = detail
        self.holds = holds
        self.bytes = bytes
        self.files = files
        self.folders = folders
        self.requiresClosedApps = requiresClosedApps
        self.clearable = clearable
        self.blocked = blocked
        self.settingsURL = settingsURL
        self.whatHappens = whatHappens
    }

    /// What the clean engine is asked to do. Traces are deleted, not moved to the Trash: a
    /// history that sits in the Trash has not been cleared. If Settings sends what is cleaned
    /// to the Trash, the engine does that here too, and the screen says so.
    public func requests() -> [CleanRequest] {
        guard clearable else { return [] }
        var out: [CleanRequest] = []
        if !files.isEmpty {
            out.append(CleanRequest(
                id: "trace:\(id):files", section: .protection, title: name, paths: files, method: .delete,
                requiresClosedApps: requiresClosedApps))
        }
        if !folders.isEmpty {
            out.append(CleanRequest(
                id: "trace:\(id):caches", section: .protection, title: "\(name) caches", paths: folders,
                method: .deleteContents, requiresClosedApps: requiresClosedApps))
        }
        return out
    }
}

/// A browser built on Chromium: where it keeps its profiles and its caches.
public struct ChromiumBrowser: Sendable, Equatable {
    public var id: String
    public var name: String
    public var bundleID: String
    /// Below ~/Library/Application Support.
    public var support: String
    /// Below ~/Library/Caches.
    public var caches: String

    public static let all: [ChromiumBrowser] = [
        ChromiumBrowser(id: "chrome", name: "Google Chrome", bundleID: "com.google.Chrome", support: "Google/Chrome", caches: "Google/Chrome"),
        ChromiumBrowser(id: "edge", name: "Microsoft Edge", bundleID: "com.microsoft.edgemac", support: "Microsoft Edge", caches: "Microsoft Edge"),
        ChromiumBrowser(id: "brave", name: "Brave", bundleID: "com.brave.Browser", support: "BraveSoftware/Brave-Browser", caches: "BraveSoftware/Brave-Browser"),
        ChromiumBrowser(id: "arc", name: "Arc", bundleID: "company.thebrowser.Browser", support: "Arc/User Data", caches: "Arc/User Data"),
        ChromiumBrowser(id: "vivaldi", name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", support: "Vivaldi", caches: "Vivaldi"),
        ChromiumBrowser(id: "opera", name: "Opera", bundleID: "com.operasoftware.Opera", support: "com.operasoftware.Opera", caches: "com.operasoftware.Opera"),
        ChromiumBrowser(id: "chromium", name: "Chromium", bundleID: "org.chromium.Chromium", support: "Chromium", caches: "Chromium"),
    ]
}

/// The saved Wi-Fi networks, or nil when the Mac has no Wi-Fi or will not say.
public typealias WiFiSource = @Sendable () async -> [String]?

/// Reads `networksetup`'s lists.
public enum WiFiNetworks {
    /// The device name of the Wi-Fi port ("en0") in the output of
    /// `networksetup -listallhardwareports`.
    public static func device(inHardwarePorts output: String) -> String? {
        var isWiFi = false
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("Hardware Port:") {
                let port = text.dropFirst("Hardware Port:".count).trimmingCharacters(in: .whitespaces)
                isWiFi = port == "Wi-Fi" || port == "AirPort"
            } else if isWiFi, text.hasPrefix("Device:") {
                let device = text.dropFirst("Device:".count).trimmingCharacters(in: .whitespaces)
                return device.isEmpty ? nil : device
            }
        }
        return nil
    }

    /// The network names in the output of `networksetup -listpreferredwirelessnetworks en0`:
    /// a heading, then one name per line behind a tab.
    public static func saved(inPreferredNetworks output: String) -> [String] {
        output.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("\t") || line.hasPrefix("    ") else { return nil }
            let name = line.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
    }

    /// Asks `networksetup`. Both commands only list.
    public static func liveSource(_ env: SystemEnvironment) -> WiFiSource {
        {
            guard !env.isDemo, let tool = env.tool("networksetup"),
                  let ports = try? await ProcessRunner.run(tool, ["-listallhardwareports"], timeout: 10), ports.ok,
                  let device = device(inHardwarePorts: ports.text),
                  let list = try? await ProcessRunner.run(tool, ["-listpreferredwirelessnetworks", device], timeout: 10), list.ok
            else { return nil }
            return saved(inPreferredNetworks: list.text)
        }
    }
}

/// Finds the traces on this Mac. Reads only; a browser's history is counted from a
/// read-only look at its database.
public struct PrivacyTraceScanner: Sendable {
    public let env: SystemEnvironment
    public let wifi: WiFiSource
    private let evaluator: RuleEvaluator

    static let fullDiskAccess = "Sauber cannot read this without Full Disk Access"
    /// Where the user gives an app Full Disk Access.
    static let fullDiskAccessURL = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
    static let wifiSettingsURL = "x-apple.systempreferences:com.apple.wifi-settings-extension"

    /// The files in a Chromium profile that hold where you have been. Bookmarks, passwords
    /// ("Login Data"), autofill ("Web Data") and settings ("Preferences") are not among them.
    public static let chromiumHistoryFiles = [
        "History", "History-journal", "Visited Links", "Top Sites", "Top Sites-journal", "Shortcuts", "Shortcuts-journal",
        "Network Action Predictor", "Network Action Predictor-journal", "History Provider Cache", "DownloadMetadata",
        // The icons of visited pages, each with the address of its page.
        "Favicons", "Favicons-journal",
    ]
    public static let chromiumCookieFiles = ["Cookies", "Cookies-journal", "Network/Cookies", "Network/Cookies-journal"]
    /// Safari's history and download list. "Bookmarks.plist" and the reading list are not among them.
    public static let safariHistoryFiles = [
        "History.db", "History.db-wal", "History.db-shm", "History.db-lock", "Downloads.plist",
        "RecentlyClosedTabs.plist", "TopSites.plist",
    ]
    /// Firefox's editions keep their profiles in one folder, so all of them must be closed.
    static let firefoxBundleIDs = ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly"]
    public static let firefoxCookieFiles = ["cookies.sqlite", "cookies.sqlite-wal", "cookies.sqlite-shm"]

    public init(env: SystemEnvironment, exclusions: [String] = [], wifi: WiFiSource? = nil) {
        self.env = env
        self.wifi = wifi ?? WiFiNetworks.liveSource(env)
        self.evaluator = RuleEvaluator(env: env, exclusions: exclusions)
    }

    public func scan() async -> [PrivacyTrace] {
        guard !env.isDemo else { return [] }
        var traces: [PrivacyTrace] = []
        if let safari = safari() { traces.append(safari) }
        traces += ChromiumBrowser.all.compactMap(chromium)
        if let firefox = firefox() { traces.append(firefox) }
        if let recent = recentItems() { traces.append(recent) }
        if let saved = await wifi() { traces.append(Self.wifiTrace(saved)) }
        return traces
    }

    // MARK: - Safari

    func safari() -> PrivacyTrace? {
        let folder = env.expand("~/Library/Safari")
        guard FSScan.exists(folder), isInPlace(folder), !evaluator.isExcluded(folder) else { return nil }
        let detail = "History, download list, caches"
        guard FSScan.isReadable(folder) else {
            return PrivacyTrace(
                id: "safari", name: "Safari", detail: "Needs Full Disk Access", holds: "Not readable", clearable: false,
                blocked: Self.fullDiskAccess, settingsURL: Self.fullDiskAccessURL)
        }
        let files = existing(Self.safariHistoryFiles.map { folder.appendingPathComponent($0) })
        let folders = [
            env.expand("~/Library/Containers/com.apple.Safari/Data/Library/Caches"),
            env.expand("~/Library/Caches/com.apple.Safari"),
        ].filter { FSScan.isReadable($0) && isClearableFolder($0) }
        let hosts = SQLiteReader.hosts(in: folder.appendingPathComponent("History.db"), query: "SELECT url FROM history_items")
        return trace(
            id: "safari", name: "Safari", detail: detail, bundleIDs: ["com.apple.Safari"], files: files, folders: folders,
            hosts: hosts, hasHistory: FSScan.exists(folder.appendingPathComponent("History.db")),
            whatHappens: "Safari forgets the pages you visited, its download list and its cached files. Bookmarks, the reading list, passwords, cookies and website data stay. History kept in iCloud can come back from your other devices.")
    }

    // MARK: - Chromium browsers

    func chromium(_ browser: ChromiumBrowser) -> PrivacyTrace? {
        let root = env.expand("~/Library/Application Support/" + browser.support)
        guard FSScan.isFolder(root), isInPlace(root), !evaluator.isExcluded(root) else { return nil }
        let detail = "History, cookies, download list, caches"
        guard FSScan.isReadable(root) else {
            return PrivacyTrace(
                id: browser.id, name: browser.name, detail: "Needs Full Disk Access", holds: "Not readable", clearable: false,
                blocked: Self.fullDiskAccess, settingsURL: Self.fullDiskAccessURL)
        }
        let cacheRoot = env.expand("~/Library/Caches/" + browser.caches)
        var files: [URL] = []
        var folders: [URL] = []
        var hosts: Set<String>?
        var hasHistory = false

        // Other apps leave folders for browsers that are not installed. Without a profile
        // there is nothing of the user's in them.
        let profiles = chromiumProfiles(root)
        guard !profiles.isEmpty else { return nil }
        for profile in profiles {
            files += existing((Self.chromiumHistoryFiles + Self.chromiumCookieFiles).map { profile.appendingPathComponent($0) })
            // A profile at the root (Opera) has its caches at the root of the cache folder.
            let cache = profile == root ? cacheRoot : cacheRoot.appendingPathComponent(profile.lastPathComponent)
            if isClearableFolder(cache) { folders.append(cache) }
            let history = profile.appendingPathComponent("History")
            if FSScan.exists(history) {
                hasHistory = true
                if let found = SQLiteReader.hosts(in: history, query: "SELECT url FROM urls") {
                    hosts = (hosts ?? []).union(found)
                }
            }
        }
        return trace(
            id: browser.id, name: browser.name, detail: detail, bundleIDs: [browser.bundleID], files: files, folders: folders,
            hosts: hosts, hasHistory: hasHistory,
            whatHappens: "\(browser.name) forgets the pages you visited, its download list, its cookies and its cached files, in every profile. You will be signed out of websites. Bookmarks, saved passwords, autofill, extensions and settings stay.")
    }

    /// The profile folders of a Chromium browser: the ones that hold a history or settings.
    /// The guest and system profiles hold nothing of the user's.
    func chromiumProfiles(_ root: URL) -> [URL] {
        func isProfile(_ url: URL) -> Bool {
            FSScan.exists(url.appendingPathComponent("History")) || FSScan.exists(url.appendingPathComponent("Preferences"))
        }
        var out = FSScan.children(root)
            .filter { FSScan.isFolder($0) && !["System Profile", "Guest Profile"].contains($0.lastPathComponent) && isProfile($0) }
            .sorted { $0.path < $1.path }
        if FSScan.exists(root.appendingPathComponent("History")) { out.insert(root, at: 0) }
        return out
    }

    // MARK: - Firefox

    func firefox() -> PrivacyTrace? {
        let root = env.expand("~/Library/Application Support/Firefox/Profiles")
        guard FSScan.isFolder(root), isInPlace(root), !evaluator.isExcluded(root) else { return nil }
        // Firefox keeps history and bookmarks in one file, so the history is left alone.
        let detail = "Cookies and caches. History shares a file with bookmarks"
        guard FSScan.isReadable(root) else {
            return PrivacyTrace(
                id: "firefox", name: "Firefox", detail: "Needs Full Disk Access", holds: "Not readable", clearable: false,
                blocked: Self.fullDiskAccess, settingsURL: Self.fullDiskAccessURL)
        }
        let cacheRoot = env.expand("~/Library/Caches/Firefox/Profiles")
        var files: [URL] = []
        var folders: [URL] = []
        var hosts: Set<String>?
        var hasHistory = false
        let profiles = FSScan.children(root).filter(FSScan.isFolder).sorted { $0.path < $1.path }
        guard !profiles.isEmpty else { return nil }
        for profile in profiles {
            files += existing(Self.firefoxCookieFiles.map { profile.appendingPathComponent($0) })
            let cache = cacheRoot.appendingPathComponent(profile.lastPathComponent)
            if isClearableFolder(cache) { folders.append(cache) }
            let places = profile.appendingPathComponent("places.sqlite")
            if FSScan.exists(places) {
                hasHistory = true
                if let found = SQLiteReader.hosts(in: places, query: "SELECT url FROM moz_places WHERE visit_count > 0") {
                    hosts = (hosts ?? []).union(found)
                }
            }
        }
        return trace(
            id: "firefox", name: "Firefox", detail: detail, bundleIDs: Self.firefoxBundleIDs, files: files, folders: folders,
            hosts: hosts, hasHistory: hasHistory,
            whatHappens: "Firefox loses its cookies and cached files, so you will be signed out of websites. Its history stays, because Firefox keeps it in the same file as your bookmarks: clear it in Firefox itself.")
    }

    // MARK: - Recent items

    func recentItems() -> PrivacyTrace? {
        let folder = env.expand("~/Library/Application Support/com.apple.sharedfilelist")
        guard FSScan.isFolder(folder), isInPlace(folder), !evaluator.isExcluded(folder) else { return nil }
        let detail = "Apple menu and Open Recent menus"
        guard FSScan.isReadable(folder) else {
            return PrivacyTrace(
                id: "recentItems", name: "Recent items", detail: "Needs Full Disk Access", holds: "Not readable", clearable: false,
                blocked: Self.fullDiskAccess, settingsURL: Self.fullDiskAccessURL)
        }
        let files = Self.recentItemLists(in: folder).filter { !evaluator.isExcluded($0) }
        let entries = files.reduce(0) { $0 + Self.entryCount(ofSharedFileList: $1) }
        return PrivacyTrace(
            id: "recentItems", name: "Recent items", detail: detail,
            holds: ProtectionFormat.plural(entries, "entry", "entries"), files: files,
            clearable: !files.isEmpty, blocked: files.isEmpty ? "There is nothing to clear" : nil,
            whatHappens: "The lists of recently opened apps, documents and servers are removed. The apps and documents themselves are not touched, and the Finder sidebar keeps its favourites. The menus empty the next time you log in.")
    }

    /// The files that hold "recent" lists. The lists of favourites in the same folder (the
    /// Finder sidebar) are never among them.
    static func recentItemLists(in folder: URL) -> [URL] {
        func isList(_ url: URL) -> Bool { url.pathExtension.hasPrefix("sfl") }
        var out = FSScan.children(folder).filter {
            isList($0) && $0.lastPathComponent.hasPrefix("com.apple.LSSharedFileList.Recent")
        }
        let perApp = folder.appendingPathComponent("com.apple.LSSharedFileList.ApplicationRecentDocuments")
        if FSScan.isFolder(perApp) { out += FSScan.children(perApp).filter(isList) }
        return out.sorted { $0.path < $1.path }
    }

    /// How many entries a shared file list holds. The file is a keyed archive of plain
    /// property-list objects with an "items" array.
    static func entryCount(ofSharedFileList file: URL) -> Int {
        guard let data = try? Data(contentsOf: file) else { return 0 }
        let classes: [AnyClass] = [NSDictionary.self, NSArray.self, NSString.self, NSData.self, NSNumber.self, NSUUID.self, NSDate.self, NSURL.self]
        guard let root = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: data) as? NSDictionary,
              let items = root["items"] as? NSArray
        else { return 0 }
        return items.count
    }

    // MARK: - Wi-Fi

    /// Saved networks are listed, not cleared: forgetting one needs an administrator, so the
    /// row sends the user to Wi-Fi settings.
    static func wifiTrace(_ saved: [String]) -> PrivacyTrace {
        PrivacyTrace(
            id: "wifi", name: "Wi-Fi networks", detail: "Networks this Mac joins on its own",
            holds: "\(ByteFormat.count(saved.count)) saved", clearable: false,
            blocked: "Forgetting a network needs an administrator. Sauber opens Wi-Fi settings, where you can remove them",
            settingsURL: wifiSettingsURL,
            whatHappens: "Nothing is removed by Sauber. In Wi-Fi settings, choose Advanced to see the list and forget networks.")
    }

    // MARK: - Shared

    private func existing(_ urls: [URL]) -> [URL] {
        urls.filter { FSScan.exists($0) && !FSScan.isFolder($0) && isInPlace($0) && !evaluator.isExcluded($0) }
    }

    private func isClearableFolder(_ url: URL) -> Bool {
        FSScan.isFolder(url) && isInPlace(url) && !evaluator.isExcluded(url)
    }

    /// Whether `url` is really where its path says: neither it nor a folder on the way to it
    /// from home is a link. A cache folder that is a link to, say, Documents would otherwise
    /// have whatever has the same name there removed.
    func isInPlace(_ url: URL) -> Bool {
        var current = url.standardizedFileURL
        while current.path.hasPrefix(env.home.path + "/") {
            if FSScan.isSymlink(current) { return false }
            current.deleteLastPathComponent()
        }
        return current.path == env.home.path
    }

    private func trace(
        id: String, name: String, detail: String, bundleIDs: [String], files: [URL], folders: [URL],
        hosts: Set<String>?, hasHistory: Bool, whatHappens: String
    ) -> PrivacyTrace {
        var size = FSMeasure()
        for url in files + folders { size.add(FSScan.measure(url)) }
        let holds: String
        if let hosts {
            holds = hosts.isEmpty ? "No history" : ProtectionFormat.plural(hosts.count, "site")
        } else {
            holds = hasHistory ? "History not readable" : "No history"
        }
        let empty = files.isEmpty && folders.allSatisfy { FSScan.children($0).isEmpty }
        return PrivacyTrace(
            id: id, name: name, detail: detail, holds: holds, bytes: size.bytes, files: files, folders: folders,
            requiresClosedApps: bundleIDs, clearable: !empty, blocked: empty ? "There is nothing to clear" : nil,
            whatHappens: whatHappens)
    }
}

/// Clears traces the user chose. Everything goes through the clean engine, which checks
/// every path again and refuses while the browser is open.
public struct PrivacyTraceCleaner: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    /// Clears the given traces. With `dryRun` nothing is changed.
    ///
    /// Only the name of a trace is taken from the caller. What is removed comes from a fresh
    /// look, so a list that is out of date, or was made up, cannot point at anything else.
    public func clear(_ traces: [PrivacyTrace], dryRun: Bool = false) async -> CleanSummary {
        let chosen = traces.filter(\.clearable)
        guard !chosen.isEmpty, !context.isDemo else { return .nothing }
        let current = await PrivacyTraceScanner(
            env: context.env, exclusions: context.settings.value.exclusions, wifi: { nil }).scan()
        var requests: [CleanRequest] = []
        var gone: [CleanOutcome] = []
        for trace in chosen {
            let found = current.first { $0.id == trace.id }?.requests() ?? []
            requests += found
            if found.isEmpty {
                gone.append(CleanOutcome(
                    id: "trace:\(trace.id):files", section: .protection, title: trace.name,
                    skipped: "there is nothing left that Sauber can clear"))
            }
        }
        var summary = requests.isEmpty
            ? CleanSummary(dryRun: dryRun)
            : await context.engine.run(requests, dryRun: dryRun, logTitle: "Clear privacy traces")
        summary.outcomes += gone
        return summary
    }

    /// What happened, in a sentence or two: what was cleared and what was left alone, with
    /// the reason. `toTrash` when Settings sends what is cleaned to the Trash.
    public static func describe(_ summary: CleanSummary, traces: [PrivacyTrace], units: ByteUnits = .decimal, toTrash: Bool = false) -> String {
        var cleared: [String] = []
        var left: [String] = []
        for trace in traces {
            let outcomes = summary.outcomes.filter { $0.id.hasPrefix("trace:\(trace.id):") }
            if let reason = outcomes.compactMap(\.skipped).first {
                left.append("\(trace.name) was left alone: \(reason).")
            } else if let failure = outcomes.flatMap(\.failures).first {
                left.append("\(trace.name) could not be cleared completely: \(failure).")
            } else if !outcomes.isEmpty {
                cleared.append(trace.name)
            }
        }
        var sentences: [String] = []
        if !cleared.isEmpty {
            let size = summary.freedBytes > 0 ? "\(ByteFormat.string(summary.freedBytes, units: units)) of traces" : "The traces"
            sentences.append(summary.freedBytes > 0
                ? "Cleared \(size) from \(ProtectionFormat.list(cleared, limit: 3))."
                : "\(size) of \(ProtectionFormat.list(cleared, limit: 3)) were cleared.")
            if toTrash { sentences.append("They are in the Trash until you empty it.") }
        }
        sentences += left
        return sentences.isEmpty ? "Nothing was cleared." : sentences.joined(separator: " ")
    }
}
