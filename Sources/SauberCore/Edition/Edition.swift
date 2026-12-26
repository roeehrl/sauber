import Darwin
import Foundation

/// Which Sauber this is. The one from the Mac App Store runs in the App Sandbox and follows
/// Apple's rules for that shop (App Review Guidelines, 2.4.5): it never runs as root, starts
/// no other program, updates only through the shop and sees only the folders the person
/// chose. The code is the same; what the App Store does not allow is switched off here.
public enum Edition: String, Sendable, CaseIterable {
    /// Downloaded from the maker. Everything.
    case direct
    case appStore

    /// What one edition has and the other may not.
    public enum Feature: Sendable, CaseIterable {
        /// The helper tool that runs as root, and what only it can do.
        case helper
        /// Sauber's own updater. The App Store updates its apps itself.
        case updater
        /// Starting other programs: launchctl, docker, brew, xcrun, tmutil, clamscan.
        case tools
        /// Turning startup items on and off and removing them, which needs launchctl.
        case startupControl
        /// The maintenance tasks. All of them run a system tool, some as root.
        case maintenance
        /// The MCP server and the `sauber` command.
        case agents
        /// The weekly scan, which a launch agent starts.
        case weeklyScan
        /// Looking for new versions of other apps, and installing them.
        case appUpdates
        /// Full Disk Access. In the sandbox it opens nothing; folders are chosen instead.
        case fullDiskAccess
        /// Emptying the Trash, which is outside every folder a person can choose.
        case emptyTrash
        /// The deep scan with ClamAV, and reading what XProtect did.
        case malwareScan
        /// The list of Wi-Fi networks and other traces read with system tools.
        case systemTraces
    }

    public func has(_ feature: Feature) -> Bool { self == .direct }

    /// The edition of the running program: the App Store's when its bundle says so or when
    /// macOS runs it in the sandbox.
    public static let current: Edition = {
        // For drawing the App Store edition's screens with a program that is in no bundle.
        if let named = ProcessInfo.processInfo.environment["SAUBER_EDITION"].flatMap(Edition.init) { return named }
        if Bundle.main.object(forInfoDictionaryKey: "SauberEdition") as? String == Edition.appStore.rawValue { return .appStore }
        return ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil ? .appStore : .direct
    }()

    /// The person's home folder. In the sandbox the usual question is answered with the
    /// app's own container, so the account is asked.
    public static func realHome() -> URL {
        if let entry = getpwuid(getuid()), let folder = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: folder), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}
