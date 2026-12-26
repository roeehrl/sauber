import Darwin
import Foundation

/// Finds out whether macOS lets Sauber read the folders it guards. macOS 27 has no call that
/// answers "does this app have Full Disk Access", so the probe tries to open a few guarded
/// folders and reads the answer from how macOS refuses.
///
/// The probe only opens a folder and closes it again. It never lists what is inside and
/// never follows a symlink.
public enum AccessProbe {
    public enum Result: String, Sendable, Codable { case granted, missing, unknown }

    /// What trying to open one folder told us.
    public enum FolderAccess: String, Sendable, Codable {
        /// The folder opened: Sauber may list it.
        case readable
        /// The folder is there and macOS (or its permissions) refused.
        case denied
        /// Nothing is at the path.
        case absent
        /// Something is there, but the attempt failed for another reason (it is a file or a
        /// symlink, or the disk reported an error). It says nothing about access.
        case unclear
    }

    /// A folder macOS keeps apps out of until the user grants Full Disk Access.
    public struct GuardedFolder: Sendable, Equatable {
        /// As a rule writes it: "~/Library/Mail".
        public let path: String
        /// As a sentence names it: "Mail".
        public let name: String
        /// Whether being refused here, while another guarded folder opens, means the grant
        /// covers only some folders. False for the permissions database, which macOS 27
        /// hides from every app.
        public let showsPartialGrant: Bool
    }

    /// The folders the probe tries, in order.
    public static let guardedFolders: [GuardedFolder] = [
        GuardedFolder(path: "~/Library/Mail", name: "Mail", showsPartialGrant: true),
        GuardedFolder(path: "~/Library/Safari", name: "Safari", showsPartialGrant: true),
        GuardedFolder(path: "~/Library/Messages", name: "Messages", showsPartialGrant: true),
        GuardedFolder(
            path: "~/Library/Application Support/com.apple.TCC", name: L("the permissions database"),
            showsPartialGrant: false),
    ]

    /// One guarded folder and what opening it told us.
    public struct Folder: Sendable, Codable, Equatable {
        public var path: String
        public var name: String
        public var access: FolderAccess

        public init(path: String, name: String, access: FolderAccess) {
            self.path = path
            self.name = name
            self.access = access
        }
    }

    /// The answer and the evidence behind it.
    public struct Report: Sendable, Codable, Equatable {
        public var result: Result
        public var folders: [Folder]
        /// Names of guarded folders macOS still refuses although another one opens: the
        /// sign of a grant limited to some folders. Empty unless `result` is `granted`.
        public var stillGuarded: [String]

        public init(result: Result, folders: [Folder], stillGuarded: [String] = []) {
            self.result = result
            self.folders = folders
            self.stillGuarded = stillGuarded
        }

        /// The state in the sample data: access granted, every folder readable.
        public static func demo() -> Report {
            Report(
                result: .granted,
                folders: AccessProbe.guardedFolders.map { Folder(path: $0.path, name: $0.name, access: .readable) })
        }
    }

    /// Whether Sauber has Full Disk Access, as far as the guarded folders can tell.
    public static func fullDiskAccess(_ env: SystemEnvironment) -> Result {
        report(env).result
    }

    /// The answer with each folder's part in it. In the demo nothing on the disk is touched.
    public static func report(_ env: SystemEnvironment) -> Report {
        if env.isDemo { return .demo() }
        let folders = guardedFolders.map { Folder(path: $0.path, name: $0.name, access: check(env.expand($0.path))) }
        let result = decide(folders.map(\.access))
        var stillGuarded: [String] = []
        if result == .granted {
            stillGuarded = zip(guardedFolders, folders)
                .filter { $0.0.showsPartialGrant && $0.1.access == .denied }
                .map { $0.1.name }
        }
        return Report(result: result, folders: folders, stillGuarded: stillGuarded)
    }

    /// Turns what the folders said into one answer. One readable folder is proof of access.
    /// With none readable, one refusal is proof that access is missing. Folders that are
    /// absent or failed for another reason prove nothing, so with only those the answer is
    /// "unknown".
    public static func decide(_ answers: [FolderAccess]) -> Result {
        if answers.contains(.readable) { return .granted }
        if answers.contains(.denied) { return .missing }
        return .unknown
    }

    /// Tries to open one folder for listing and says how that went. The folder is closed
    /// again at once; nothing in it is read.
    public static func check(_ url: URL) -> FolderAccess {
        // O_NOFOLLOW: a symlink is not followed. O_NONBLOCK: never wait on a slow volume.
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if descriptor >= 0 {
            close(descriptor)
            return .readable
        }
        switch errno {
        case EPERM, EACCES: return .denied
        case ENOENT: return .absent
        default: return .unclear
        }
    }

    /// Whether a scan can list this folder. False for a folder macOS guards while Full Disk
    /// Access is missing, and for anything that is not a folder.
    public static func canRead(_ url: URL) -> Bool {
        check(url) == .readable
    }

    /// Whether the folder is there and only permission keeps Sauber out: the case a section
    /// reports as "needs Full Disk Access".
    public static func isRefused(_ url: URL) -> Bool {
        check(url) == .denied
    }
}
