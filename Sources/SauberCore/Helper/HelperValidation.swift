import Darwin.membership
import Foundation

/// Why the helper refuses a task.
public enum HelperRejection: Error, Sendable, Equatable, CustomStringConvertible {
    case notAdministrator
    case systemLabelsUnreadable
    case badLabel(String)
    case appleLabel(String)
    case ownLabel(String)
    case systemUser(UInt32)
    case unknownUser(UInt32)
    case otherUser(UInt32)
    case notAbsolute(String)
    case traversal(String)
    case notInAllowedFolder(String)
    case notBundleIdentifier(String)
    case applePath(String)
    case ownPath(String)
    case folderNotReal(String)
    case missing(String)
    case symlink(String)
    case notFileOrFolder(String)

    public var description: String {
        switch self {
        case .notAdministrator: "only an administrator of this Mac can use the helper tool"
        case .systemLabelsUnreadable: "the labels of macOS's own daemons could not be read"
        case .badLabel(let l): "\"\(l)\" is not a launchd label"
        case .appleLabel(let l): "\(l) belongs to macOS and is left alone"
        case .ownLabel(let l): "\(l) is part of Sauber"
        case .systemUser(let u): "User \(u) is a system account"
        case .unknownUser(let u): "There is no user \(u) on this Mac"
        case .otherUser(let u): "User \(u) is not the one who asked"
        case .notAbsolute(let p): "\(p) is not a full path"
        case .traversal(let p): "\(p) is not a plain path"
        case .notInAllowedFolder(let p): "\(p) is not directly inside a folder the helper cleans"
        case .notBundleIdentifier(let p): "\(p) is not named like an app's identifier"
        case .applePath(let p): "\(p) belongs to macOS and is left alone"
        case .ownPath(let p): "\(p) is part of Sauber"
        case .folderNotReal(let p): "\(p) is not a real folder"
        case .missing(let p): "\(p) is not there"
        case .symlink(let p): "\(p) is a link"
        case .notFileOrFolder(let p): "\(p) is neither a file nor a folder"
        }
    }
}

/// The checks the helper makes on everything it is asked, on its own side. The app checks
/// too, but the helper runs as root and trusts no one's arguments. Nothing here needs root,
/// so every rejection is tested.
public struct HelperValidator: Sendable {
    /// "/" in the helper. In tests, a folder that stands in for it.
    public var root: URL
    public var userExists: @Sendable (UInt32) -> Bool
    /// Whether an account is an administrator of this Mac.
    public var isAdministrator: @Sendable (UInt32) -> Bool

    public init(
        root: URL = URL(fileURLWithPath: "/"),
        userExists: @escaping @Sendable (UInt32) -> Bool = { getpwuid($0) != nil },
        isAdministrator: @escaping @Sendable (UInt32) -> Bool = { AdministratorGroup.contains($0) }
    ) {
        self.root = root
        self.userExists = userExists
        self.isAdministrator = isAdministrator
    }

    /// The only folders a leftover may be removed from, and only as a direct child.
    public static let leftoverFolders: [String] = [
        "/Library/Application Support",
        "/Library/Caches",
        "/Library/Preferences",
        "/Library/Logs",
        "/Library/LaunchAgents",
        "/Library/LaunchDaemons",
        "/Library/PrivilegedHelperTools",
    ]

    /// Accounts below this number belong to macOS.
    public static let firstUserID: UInt32 = 500

    /// Throws unless the one who asks may use the helper and the task's arguments are ones it
    /// acts on. `callerUID` is the user at the other end of the connection.
    public func check(_ task: HelperTask, callerUID: UInt32?) throws {
        try checkCaller(callerUID)
        switch task {
        case .thinLocalSnapshots, .listLocalSnapshots, .flushDNSCache, .reindexSpotlight, .verifyStartupDisk,
             .dumpBackgroundItems, .measureSystemJunk, .cleanSystemJunk:
            return
        case .resetHomePermissions(let uid):
            try checkUser(uid, callerUID: callerUID)
        case .setSystemDaemon(let label, _):
            try Self.checkLabel(label)
            try checkIsNotSystemDaemon(label)
        case .removeSystemLeftover(let path):
            let place = try Self.checkLeftoverPath(path)
            _ = try openLeftover(place)
        }
    }

    // MARK: - Labels

    /// A launchd label the helper may turn on or off: letters, digits, dot, dash and
    /// underscore only, and neither Apple's nor Sauber's own.
    public static func checkLabel(_ label: String) throws {
        let bytes = Array(label.utf8)
        guard !bytes.isEmpty, bytes.count <= 255, bytes.allSatisfy(isLabelByte), isLetterOrDigit(bytes[0]) else {
            throw HelperRejection.badLabel(label)
        }
        if isApple(label) { throw HelperRejection.appleLabel(label) }
        if isOwn(label) { throw HelperRejection.ownLabel(label) }
    }

    /// macOS's own daemons do not all have a label that starts with "com.apple": remote login
    /// is "com.openssh.sshd" and printing "org.cups.cupsd". Every label that a property list
    /// in /System/Library/LaunchDaemons names is refused. If those cannot be read there is no
    /// telling whose the label is, so that is a refusal too.
    public func checkIsNotSystemDaemon(_ label: String) throws {
        guard let folder = SecureFolder.open("/System/Library/LaunchDaemons", below: root) else {
            throw HelperRejection.systemLabelsUnreadable
        }
        let files = folder.names().filter { $0.hasSuffix(".plist") }
        // macOS always has daemons, so an empty list is not an answer.
        guard !files.isEmpty else { throw HelperRejection.systemLabelsUnreadable }
        let wanted = label.lowercased()
        for file in files {
            if file.lowercased() == wanted + ".plist" { throw HelperRejection.appleLabel(label) }
            guard let data = folder.contents(of: file, limit: Self.largestPropertyList) else {
                throw HelperRejection.systemLabelsUnreadable
            }
            if Self.label(in: data)?.lowercased() == wanted { throw HelperRejection.appleLabel(label) }
        }
    }

    /// Property lists of launchd jobs are small. Anything bigger than this is not one.
    static let largestPropertyList = 1 << 20

    /// The label a launchd property list gives its job.
    static func label(in propertyList: Data) -> String? {
        let object = try? PropertyListSerialization.propertyList(from: propertyList, format: nil)
        return (object as? [String: Any])?["Label"] as? String
    }

    // MARK: - Users

    /// The helper's Mach service can be reached from every account on the Mac. What it does
    /// is what macOS asks an administrator's password for, so it works for administrators
    /// only. A caller that cannot be named is not one.
    public func checkCaller(_ uid: UInt32?) throws {
        guard let uid, uid == 0 || isAdministrator(uid) else { throw HelperRejection.notAdministrator }
    }

    /// A user whose home folder may be reset: a real account, not a system one, and the
    /// one who is asking.
    public func checkUser(_ uid: UInt32, callerUID: UInt32?) throws {
        guard uid >= Self.firstUserID else { throw HelperRejection.systemUser(uid) }
        guard userExists(uid) else { throw HelperRejection.unknownUser(uid) }
        guard let callerUID, callerUID == uid else { throw HelperRejection.otherUser(uid) }
    }

    // MARK: - Leftovers

    /// A leftover's place: one of the allowed folders and a name inside it.
    public struct LeftoverPlace: Sendable, Equatable {
        public var folder: String
        public var name: String
    }

    /// Checks the path as text: a full, plain path, directly inside one of the allowed
    /// folders, named like an app's identifier, and neither Apple's nor Sauber's.
    public static func checkLeftoverPath(_ path: String) throws -> LeftoverPlace {
        guard path.hasPrefix("/") else { throw HelperRejection.notAbsolute(path) }
        let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.contains(".."), !parts.contains("."), !parts.contains(""),
              !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
        else { throw HelperRejection.traversal(path) }
        guard parts.count >= 2 else { throw HelperRejection.notInAllowedFolder(path) }

        let name = parts[parts.count - 1]
        let folder = "/" + parts.dropLast().joined(separator: "/")
        guard leftoverFolders.contains(folder) else { throw HelperRejection.notInAllowedFolder(path) }
        guard looksLikeBundleIdentifier(name) else { throw HelperRejection.notBundleIdentifier(path) }
        if isApple(name) { throw HelperRejection.applePath(path) }
        if isOwn(name) { throw HelperRejection.ownPath(path) }
        return LeftoverPlace(folder: folder, name: name)
    }

    /// Checks the place on the disk and opens its folder: the folder must be a real folder
    /// all the way down, and the leftover a file or a folder, never a link.
    public func openLeftover(_ place: LeftoverPlace) throws -> SecureFolder {
        let path = place.folder + "/" + place.name
        guard let folder = SecureFolder.open(place.folder, below: root) else {
            throw HelperRejection.folderNotReal(place.folder)
        }
        guard let st = folder.status(of: place.name) else { throw HelperRejection.missing(path) }
        if SecureFolder.isLink(st) { throw HelperRejection.symlink(path) }
        guard SecureFolder.isFolder(st) || SecureFolder.isFile(st) else { throw HelperRejection.notFileOrFolder(path) }
        return folder
    }

    /// "com.vendor.app" or "com.vendor.app.plist": at least three parts of letters, digits,
    /// dashes and underscores, the first one letters only.
    public static func looksLikeBundleIdentifier(_ name: String) -> Bool {
        var base = name
        if base.lowercased().hasSuffix(".plist") { base = String(base.dropLast(6)) }
        guard base.utf8.count <= 200 else { return false }
        let parts = base.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return false }
        for part in parts {
            guard !part.isEmpty, part.utf8.allSatisfy({ isLetterOrDigit($0) || $0 == 45 || $0 == 95 }) else { return false }
        }
        let first = parts[0].utf8
        return first.count >= 2 && first.allSatisfy(isLetter)
    }

    // MARK: - Whose it is

    /// Apple's own: "com.apple" and everything below it, however it is capitalised.
    public static func isApple(_ identifier: String) -> Bool {
        let lower = identifier.lowercased()
        return lower == "com.apple" || lower.hasPrefix("com.apple.")
    }

    /// Sauber's own: the app, its helper and its schedule.
    public static func isOwn(_ identifier: String) -> Bool {
        let lower = identifier.lowercased()
        let own = AppInfo.bundleID.lowercased()
        return lower == own || lower.hasPrefix(own + ".")
    }

    private static func isLetter(_ b: UInt8) -> Bool {
        (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
    }

    private static func isLetterOrDigit(_ b: UInt8) -> Bool {
        isLetter(b) || (b >= 48 && b <= 57)
    }

    private static func isLabelByte(_ b: UInt8) -> Bool {
        isLetterOrDigit(b) || b == 46 || b == 45 || b == 95
    }
}

/// The group macOS keeps its administrators in.
public enum AdministratorGroup {
    /// The group "admin" has this number on every Mac.
    static let groupID: gid_t = 80

    /// Whether an account is in the group, directly or through another group. An account that
    /// cannot be looked up is not.
    public static func contains(_ uid: UInt32) -> Bool {
        var user = [UInt8](repeating: 0, count: 16)
        var group = [UInt8](repeating: 0, count: 16)
        var isMember: Int32 = 0
        guard mbr_uid_to_uuid(uid, &user) == 0, mbr_gid_to_uuid(groupID, &group) == 0,
              mbr_check_membership(&user, &group, &isMember) == 0
        else { return false }
        return isMember == 1
    }
}
