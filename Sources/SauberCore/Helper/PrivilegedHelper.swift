import Foundation

/// The complete list of things the root helper will do. There is no "run this command":
/// each case is one fixed job, and the helper checks its arguments again on its side.
public enum HelperTask: Codable, Sendable, Equatable {
    /// Returns the space held by local Time Machine snapshots to the disk.
    case thinLocalSnapshots
    /// Lists local Time Machine snapshots; `bytes` in the reply is what they hold.
    case listLocalSnapshots
    case flushDNSCache
    case reindexSpotlight
    case verifyStartupDisk
    /// Resets ownership and permissions of one user's home folder.
    case resetHomePermissions(uid: UInt32)
    /// The system's record of login and background items, as text.
    case dumpBackgroundItems
    /// Turns a system launch daemon on or off by its label.
    case setSystemDaemon(label: String, enabled: Bool)
    /// Sizes of system cache and log folders the user cannot read.
    case measureSystemJunk
    /// Clears system caches and old system logs. The helper decides which paths.
    case cleanSystemJunk
    /// Removes a leftover of an uninstalled app from /Library. The helper accepts only
    /// paths inside its short list of folders.
    case removeSystemLeftover(path: String)
    /// Moves an app that belongs to the administrator from /Applications to the Trash of the
    /// user who asks, and hands it to that user so it can be put back or the Trash emptied.
    /// The reply's `output` is where it is in the Trash.
    case trashApplication(path: String, uid: UInt32)
}

public struct HelperReply: Codable, Sendable, Equatable {
    public var ok: Bool
    /// What the task printed, or why it failed.
    public var output: String
    /// A size, where the task has one to report.
    public var bytes: Int64

    public init(ok: Bool, output: String = "", bytes: Int64 = 0) {
        self.ok = ok
        self.output = output
        self.bytes = bytes
    }
}

public enum HelperStatus: String, Codable, Sendable {
    /// Not registered with macOS.
    case notInstalled
    /// Registered, waiting for the user to allow it in System Settings, Login Items.
    case needsApproval
    case installed
    /// This build cannot have a helper (not signed by a developer, or not inside the app).
    case unavailable
}

public enum HelperError: Error, Sendable, CustomStringConvertible {
    case unavailable(String)
    case failed(String)

    public var description: String {
        switch self {
        case .unavailable(let why): why
        case .failed(let why): why
        }
    }
}

/// The few jobs that need root, done by a small helper that launchd starts on request.
public protocol PrivilegedHelper: Sendable {
    func status() async -> HelperStatus
    /// The helper's own version, to compare with the app's after an update.
    func version() async -> String?
    func install() async throws
    func uninstall() async throws
    func run(_ task: HelperTask) async throws -> HelperReply
}

/// Stands in where there is no helper: tests, the demo, the command line.
public struct UnavailableHelper: PrivilegedHelper {
    public init() {}
    public func status() async -> HelperStatus { .unavailable }
    public func version() async -> String? { nil }
    public func install() async throws { throw HelperError.unavailable(L("This copy of Sauber has no helper tool")) }
    public func uninstall() async throws {}
    public func run(_ task: HelperTask) async throws -> HelperReply {
        throw HelperError.unavailable(L("The helper tool is not installed"))
    }
}
