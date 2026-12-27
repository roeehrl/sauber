import Foundation

/// Why Sauber refuses to remove something.
public enum SafetyError: Error, Sendable, Equatable, CustomStringConvertible {
    case notAbsolute(String)
    case traversal(String)
    case outsideAllowedPlaces(String)
    case protected(String)
    case tooBroad(String)
    case leavesItsFolder(String)
    case anotherVolume(String)

    public var description: String {
        switch self {
        case .notAbsolute(let p): L("\(p) is not a full path")
        case .traversal(let p): L("\(p) contains \"..\"")
        case .outsideAllowedPlaces(let p): L("\(p) is outside the places Sauber cleans")
        case .protected(let p): L("\(p) is protected and is never removed")
        case .tooBroad(let p): L("\(p) is a whole top-level folder")
        case .leavesItsFolder(let p): L("\(p) leads through a link to somewhere else")
        case .anotherVolume(let p): L("\(p) is on another disk, which Sauber does not clean")
        }
    }
}

/// The one place that decides whether a path may be removed. Every clean goes through it,
/// and it says no whenever it is unsure.
public struct PathSafety: Sendable {
    public let env: SystemEnvironment

    public init(env: SystemEnvironment) {
        self.env = env
    }

    /// Folders below home that are never touched, whatever a rule says.
    public static let protectedHomePaths: [String] = [
        "Library/Keychains", "Library/Mail", "Library/Messages", "Library/Mobile Documents",
        "Library/CloudStorage", "Library/Calendars", "Library/Contacts", "Library/Photos",
        "Library/Application Support/AddressBook", "Library/Application Support/MobileSync",
        "Library/Application Support/com.apple.TCC",
        "Library/Accounts", "Library/Cookies", "Library/HomeKit", "Library/IdentityServices",
        ".ssh", ".gnupg", ".aws", ".kube", ".m2", ".rustup", ".docker/config.json", ".config/gh",
        ".zshrc", ".zprofile", ".bashrc", ".bash_profile", ".gitconfig", ".netrc",
    ]

    /// File types that hold a library of the user's own things.
    public static let protectedExtensions: Set<String> = [
        "photoslibrary", "musiclibrary", "tvlibrary", "keychain", "keychain-db", "sparsebundle",
        "vmwarevm", "pvm", "utm", "qcow2", "vmdk", "vdi", "raw",
    ]

    /// The protected types that are a virtual machine or a disk of one. A request that
    /// names such a thing as a machine, on a row that lists machines, may remove it; every
    /// other rule still finds it protected.
    public static let machineExtensions: Set<String> = ["vmwarevm", "pvm", "utm", "qcow2", "vmdk", "vdi"]

    /// Throws unless `url` may be removed with `method`. With `machineFiles` the thing
    /// itself may be a virtual machine or its disk; nothing inside one ever is.
    public func check(_ url: URL, method: CleanMethod, machineFiles: Bool = false) throws {
        let path = url.path
        guard path.hasPrefix("/") else { throw SafetyError.notAbsolute(path) }
        guard !url.pathComponents.contains("..") else { throw SafetyError.traversal(path) }
        guard url.lastPathComponent != "." else { throw SafetyError.traversal(path) }
        // Foundation tidies "/private/var" to "/var" only for paths that exist, and a link
        // whose target is gone does not count as existing. Tidy the folder it is in instead.
        let std = url.deletingLastPathComponent().standardizedFileURL.appendingPathComponent(url.lastPathComponent)

        // Emptying a link would empty whatever it points to, wherever that is.
        if method == .deleteContents, FSScan.isSymlink(std) { throw SafetyError.leavesItsFolder(path) }

        // Below home, no folder on the way may be a link. It could lead to other folders of
        // the user's that the path does not show.
        if let rel = relative(std, to: env.home), rel.count > 1 {
            var step = env.home
            for part in rel.dropLast() {
                step.appendPathComponent(part)
                if FSScan.isSymlink(step) { throw SafetyError.leavesItsFolder(path) }
            }
        }

        // The folder the thing is in must really be where its path says: a link on the way
        // may not lead out of the places Sauber cleans. The last part is never followed.
        let parent = std.deletingLastPathComponent().resolvingSymlinksInPath()
        let real = parent.appendingPathComponent(std.lastPathComponent)

        for candidate in [std, real] {
            try checkPlace(candidate, method: method, displayed: path, machineFiles: machineFiles)
        }
        if std.path != real.path, relative(real, to: homeResolved) == nil, !isAllowedOutsideHome(real, method: method) {
            throw SafetyError.leavesItsFolder(path)
        }
        try checkVolume(std)
    }

    /// Throws when `url` is on another volume than the folders Sauber cleans: a disk, disk
    /// image or network share is mounted there or further up. A mounted disk looks like any
    /// other folder, and removing it would remove everything on the disk.
    public func checkVolume(_ url: URL) throws {
        // Nothing there, so nothing to remove.
        guard let volume = env.volume(of: url) else { return }
        let below = relative(url, to: env.home) ?? relative(url, to: homeResolved)
        let expected = env.volume(of: below == nil ? url.deletingLastPathComponent() : homeResolved)
        guard volume == expected else { throw SafetyError.anotherVolume(url.path) }
    }

    public func isSafe(_ url: URL, method: CleanMethod, machineFiles: Bool = false) -> Bool {
        (try? check(url, method: method, machineFiles: machineFiles)) != nil
    }

    // MARK: - Rules

    private var homeResolved: URL { env.home.resolvingSymlinksInPath() }

    private func checkPlace(_ url: URL, method: CleanMethod, displayed: String, machineFiles: Bool = false) throws {
        let rel = relative(url, to: env.home) ?? relative(url, to: homeResolved)
        guard let rel else {
            guard isAllowedOutsideHome(url, method: method) else { throw SafetyError.outsideAllowedPlaces(displayed) }
            return
        }
        guard !rel.isEmpty else { throw SafetyError.tooBroad(displayed) }

        // Mac disks ignore case by default, so "library/keychains" is the same folder.
        let joined = rel.joined(separator: "/").lowercased()
        for p in Self.protectedHomePaths.map({ $0.lowercased() }) where joined == p || joined.hasPrefix(p + "/") {
            throw SafetyError.protected(displayed)
        }
        for (i, part) in rel.enumerated() {
            let ext = (part as NSString).pathExtension.lowercased()
            guard Self.protectedExtensions.contains(ext) else { continue }
            // Only the machine itself, whole, and never by emptying it.
            let isTheMachine = machineFiles && i == rel.count - 1 && method != .deleteContents
                && Self.machineExtensions.contains(ext)
            // "~/Library/Containers/com.utmapp.UTM" is an app's container that happens to
            // end like a machine. UTM keeps its machines in there.
            let isContainer = machineFiles && i == 2 && rel.count > 3 && rel[0].lowercased() == "library"
                && rel[1].lowercased() == "containers"
            if !isTheMachine, !isContainer { throw SafetyError.protected(displayed) }
        }
        // Apple's own containers hold app data. Only their cache folders may be emptied.
        let low = rel.map { $0.lowercased() }
        if low.count >= 3, low[0] == "library", low[1] == "containers" || low[1] == "group containers" {
            let owner = low[2]
            if owner.hasPrefix("com.apple.") || owner.hasPrefix("group.com.apple.") {
                let inCaches = low.count >= 6 && low[3] == "data" && low[4] == "library" && low[5] == "caches"
                if !inCaches { throw SafetyError.protected(displayed) }
            }
        }
        // A whole top-level folder of home is too much to remove in one go. The Trash is the
        // one exception, and only to be emptied.
        if rel.count == 1 {
            if rel[0] == ".Trash", method == .deleteContents { return }
            if FSScan.isFolder(url) { throw SafetyError.tooBroad(displayed) }
        }
        // "~/Library/<folder>" is still too broad to remove. Only Caches and Logs may be
        // emptied whole.
        if rel.count == 2, low[0] == "library", FSScan.isFolder(url) {
            guard method == .deleteContents, ["Caches", "Logs"].contains(rel[1]) else {
                throw SafetyError.tooBroad(displayed)
            }
        }
    }

    /// Outside home, the app itself only moves applications to the Trash. Everything else
    /// that belongs to the system goes through the helper, which has its own short list.
    private func isAllowedOutsideHome(_ url: URL, method: CleanMethod) -> Bool {
        guard method == .trash, url.pathExtension == "app" else { return false }
        let apps = env.expand("/Applications")
        guard let rel = relative(url, to: apps) ?? relative(url, to: apps.resolvingSymlinksInPath()) else { return false }
        return rel.count == 1 || (rel.count == 2 && rel[0] == "Utilities")
    }

    /// The path parts of `url` below `base`, or nil if it is not below it.
    private func relative(_ url: URL, to base: URL) -> [String]? {
        let a = url.standardizedFileURL.pathComponents
        let b = base.standardizedFileURL.pathComponents
        guard a.count >= b.count, Array(a.prefix(b.count)) == b else { return nil }
        return Array(a.dropFirst(b.count))
    }
}
