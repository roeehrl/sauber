import Foundation

/// Finds support files in ~/Library whose app is gone.
///
/// It errs on the side of leaving things. A folder is a leftover only when all of this holds:
/// its name is a bundle ID; it is not Apple's; no installed app, running app or launch agent
/// has that ID, a related ID or the same vendor; macOS knows no app with that ID anywhere;
/// something shows the ID was an app's (a preference file, a saved window state or a
/// container: a command-line tool's cache has none of these); nothing in it has changed for
/// two weeks; and it takes enough space to be worth a row. Whatever is listed is never
/// selected for the user and goes to the Trash, not away.
public struct LeftoverFinder: Sendable {
    public let env: SystemEnvironment
    public let index: LibraryIndex
    public let exclusions: [String]
    /// Whether macOS knows an app with this bundle ID outside the folders Sauber lists.
    public let isRegistered: @Sendable (String) -> Bool
    /// A folder that changed more recently than this is in use by something, app or not.
    public let quietDays: Int
    /// Whether other apps' containers may be read. Without Full Disk Access macOS asks the
    /// user about each one, so they are left out instead.
    public let readContainers: Bool
    /// Leftovers smaller than this are not listed: a stray preference file frees nothing.
    public let minimumBytes: Int64

    public init(
        env: SystemEnvironment, index: LibraryIndex, exclusions: [String] = [], quietDays: Int = 14,
        readContainers: Bool = true, minimumBytes: Int64 = 1_000_000,
        isRegistered: @escaping @Sendable (String) -> Bool = { _ in false }
    ) {
        self.env = env
        self.index = index
        self.exclusions = exclusions
        self.quietDays = quietDays
        self.readContainers = readContainers
        self.minimumBytes = minimumBytes
        self.isRegistered = isRegistered
    }

    /// The places macOS itself makes for an app, named after its bundle ID. Finding one is
    /// the sign that the ID belonged to an app and not to a tool that only keeps a cache.
    static let appEvidence: Set<LibraryIndex.Folder> = [.preferences, .savedState, .containers]

    /// The folders that are searched, and what a row calls each.
    static let places: [(folder: LibraryIndex.Folder, title: String)] = [
        (.support, L("App data")), (.caches, L("Caches")), (.containers, L("App data")),
        (.preferences, L("Preferences")), (.savedState, L("Saved state")), (.logs, L("Logs")),
    ]

    /// - Parameters:
    ///   - installed: the bundle IDs of everything that is installed.
    ///   - running: the bundle IDs of the apps that are open.
    ///   - only: look at this ID and no other, for asking again before a removal.
    public func find(installed: [String], running: Set<String>, only: String? = nil) -> [Leftover] {
        // Anything with one of these IDs, a related ID or the same vendor is in use.
        let inUse = Set((installed + Array(running) + index.allAgentLabels).map { $0.lowercased() })
        let vendorsInUse = Set(inUse.map(Self.vendorKey))
        let safety = PathSafety(env: env)

        var grouped: [String: (id: String, places: [(URL, String)], wasApp: Bool)] = [:]
        for (folder, title) in Self.places where folder != .containers || readContainers {
            for url in index.children(folder) {
                guard let id = Self.identifier(of: url, in: folder), Self.isReverseDNS(id), !Self.isApple(id) else { continue }
                let key = id.lowercased()
                guard only == nil || only?.lowercased() == key else { continue }
                guard !vendorsInUse.contains(Self.vendorKey(key)),
                      !inUse.contains(where: { Self.related($0, key) }),
                      !AppFootprint.touchesExclusion(url, exclusions, env), safety.isSafe(url, method: .trash)
                else { continue }
                grouped[key, default: (id: id, places: [], wasApp: false)].places.append((url, title))
                if Self.appEvidence.contains(folder) { grouped[key]?.wasApp = true }
            }
        }

        let cutoff = env.now().addingTimeInterval(-Double(quietDays) * 86_400)
        var out: [Leftover] = []
        for (key, group) in grouped where group.wasApp {
            // Ask macOS last: it is the slowest check, and most candidates are gone by now.
            guard !Self.candidateIDs(key).contains(where: isRegistered) else { continue }
            var places: [Leftover.Place] = []
            var lastChanged: Date?
            var unreadable = false
            for (url, title) in group.places {
                let m = FSScan.measure(url)
                if m.unreadable > 0 { unreadable = true }
                let own = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                for d in [m.newest, own].compactMap({ $0 }) { lastChanged = max(lastChanged ?? d, d) }
                places.append(Leftover.Place(url: url, title: title, evidence: env.display(url), bytes: m.bytes))
            }
            // What cannot be read cannot be judged: leave it.
            guard !unreadable, let changed = lastChanged, changed < cutoff else { continue }
            let leftover = Leftover(
                id: group.id, name: Self.readableName(group.id),
                places: places.sorted { ($0.bytes, $1.evidence) > ($1.bytes, $0.evidence) }, lastChanged: changed)
            if leftover.bytes >= max(minimumBytes, 1) { out.append(leftover) }
        }
        return out.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
    }

    // MARK: - The decisions, one by one

    /// The bundle ID a file or folder is named after, or nil if it is not that kind of thing.
    static func identifier(of url: URL, in folder: LibraryIndex.Folder) -> String? {
        guard !FSScan.isSymlink(url) else { return nil }
        let name = url.lastPathComponent
        switch folder {
        case .preferences:
            guard name.lowercased().hasSuffix(".plist"), !FSScan.isFolder(url) else { return nil }
            return String(name.dropLast(".plist".count))
        case .savedState:
            guard name.lowercased().hasSuffix(".savedstate") else { return nil }
            return String(name.dropLast(".savedState".count))
        default:
            return FSScan.isFolder(url) ? name : nil
        }
    }

    /// First parts of a bundle ID that are domains people register. A name must start with
    /// one of them to count as a bundle ID at all.
    static let domains: Set<String> = [
        "com", "org", "net", "io", "app", "dev", "co", "ai", "me", "eu", "de", "uk", "us", "fr", "ch", "at",
        "nl", "se", "no", "fi", "dk", "it", "es", "pt", "be", "ie", "pl", "cz", "hu", "ro", "gr", "tr", "ru",
        "ua", "il", "in", "jp", "kr", "cn", "tw", "hk", "sg", "au", "nz", "ca", "mx", "br", "ar", "za",
        "edu", "gov", "info", "biz", "tv", "cc", "xyz", "tech", "sh", "so", "to", "fm", "im", "is", "ly",
        "gg", "one", "pro", "cloud", "studio", "software", "systems", "tools", "works",
    ]

    /// "com.vendor.app": at least three parts, a registered domain first, nothing odd in
    /// between. "Google", "default.store" and "python3.11.cache" are not bundle IDs.
    public static func isReverseDNS(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, let first = parts.first, domains.contains(String(first)) else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }

    public static func isApple(_ id: String) -> Bool {
        let l = id.lowercased()
        return l == "com.apple" || l.hasPrefix("com.apple.")
    }

    /// The same ID, or one is the other with more parts: "com.foo.app" and
    /// "com.foo.app.helper" are related, "com.foo.app" and "com.foo.app2" are not.
    public static func related(_ a: String, _ b: String) -> Bool {
        let x = a.lowercased(), y = b.lowercased()
        return x == y || x.hasPrefix(y + ".") || y.hasPrefix(x + ".")
    }

    /// The part of an ID that names who made it: "com.google" for "com.google.Chrome".
    /// Where the second part is a hosting site, the account is the vendor: "io.github.someone".
    public static func vendorKey(_ id: String) -> String {
        let parts = id.lowercased().split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return id.lowercased() }
        let hosts: Set<String> = ["github", "gitlab", "bitbucket", "sourceforge", "codeberg"]
        let take = hosts.contains(parts[1]) ? 3 : 2
        return parts.prefix(take).joined(separator: ".")
    }

    /// The ID and its shorter forms that could still name an app: for
    /// "com.foo.app.helper", also "com.foo.app".
    static func candidateIDs(_ id: String) -> [String] {
        let parts = id.split(separator: ".").map(String.init)
        guard parts.count > 3 else { return [id] }
        return (3...parts.count).reversed().map { parts.prefix($0).joined(separator: ".") }
    }

    /// A name to show beside the ID: "org.mozilla.firefox" → "Firefox".
    static func readableName(_ id: String) -> String {
        let generic: Set<String> = ["app", "client", "desktop", "mac", "macos", "osx", "xos", "ios", "helper", "agent", "main"]
        let parts = id.split(separator: ".").map(String.init)
        var pick = parts.last ?? id
        if generic.contains(pick.lowercased()), parts.count >= 2 { pick = parts[parts.count - 2] }
        return pick.prefix(1).uppercased() + pick.dropFirst()
    }
}
