import Foundation

/// Names that must be the same everywhere: the bundle, the helper, the repository.
public enum AppInfo {
    public static let name = "Sauber"
    public static let bundleID = "io.github.roeehrl.sauber"
    public static let helperLabel = "io.github.roeehrl.sauber.helper"
    public static let scheduleLabel = "io.github.roeehrl.sauber.schedule"
    /// The GitHub repository releases come from.
    public static let repository = "roeehrl/sauber"

    /// The version of the app this code is running in. A build that is not inside the app
    /// (tests, `swift run`) says "0.0.0-dev".
    public static var version: String {
        if let v = appInfoDictionary?["CFBundleShortVersionString"] as? String, !v.isEmpty { return v }
        return "0.0.0-dev"
    }

    /// The release key built into this copy, or nil for a build that cannot install updates.
    public static var releasePublicKey: String? {
        guard let k = appInfoDictionary?["SauberReleasePublicKey"] as? String, !k.isEmpty else { return nil }
        return k
    }

    /// The Sauber.app this code runs inside, whether it is the app itself or the command in
    /// its Resources folder. Nil when run from a build folder.
    public static var appBundleURL: URL? {
        // Another app can be around this code too: Xcode, when it runs the tests.
        guard let url = enclosingApp, let id = info(of: url)?["CFBundleIdentifier"] as? String, id == bundleID else { return nil }
        return url
    }

    private static var enclosingApp: URL? {
        if Bundle.main.bundleURL.pathExtension == "app" { return Bundle.main.bundleURL }
        guard let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        var url = exe
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if url.pathExtension == "app" { return url }
        }
        return nil
    }

    private static var appInfoDictionary: [String: Any]? { appBundleURL.flatMap(info(of:)) }

    private static func info(of app: URL) -> [String: Any]? {
        if app == Bundle.main.bundleURL { return Bundle.main.infoDictionary }
        return NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
    }
}

/// Where Sauber keeps its own files.
public struct AppPaths: Sendable {
    public var support: URL

    public init(support: URL) {
        self.support = support
    }

    public static func live(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AppPaths {
        AppPaths(support: home.appendingPathComponent("Library/Application Support/Sauber"))
    }

    public var settings: URL { support.appendingPathComponent("settings.json") }
    public var log: URL { support.appendingPathComponent("log") }
    public var trashJournal: URL { support.appendingPathComponent("trash-journal.json") }
    /// Small files that remember things between runs: the last scan, the last update check.
    public var state: URL { support.appendingPathComponent("state") }
}

/// What every part of Sauber is handed: where to look, the settings, the log, the engine
/// that removes things and the helper for what needs root.
public final class AppContext: Sendable {
    public let env: SystemEnvironment
    public let paths: AppPaths
    public let settings: SettingsStore
    public let log: ActivityLog
    public let journal: TrashJournal
    public let engine: CleanEngine
    public let helper: any PrivilegedHelper

    public init(
        env: SystemEnvironment, paths: AppPaths, settings: SettingsStore, log: ActivityLog,
        journal: TrashJournal, helper: any PrivilegedHelper, moveToTrash: (@Sendable (URL) throws -> URL)? = nil
    ) {
        self.env = env
        self.paths = paths
        self.settings = settings
        self.log = log
        self.journal = journal
        self.engine = CleanEngine(
            env: env, journal: journal, log: log, moveToTrash: moveToTrash,
            cacheRemoval: { settings.value.cacheRemoval }, exclusions: { settings.value.exclusions })
        self.helper = helper
    }

    public var isDemo: Bool { env.isDemo }

    /// The real thing.
    public static func live(helper: any PrivilegedHelper = UnavailableHelper()) -> AppContext {
        let env = SystemEnvironment.live()
        let paths = AppPaths.live(home: env.home)
        return AppContext(
            env: env, paths: paths, settings: SettingsStore(file: paths.settings),
            log: ActivityLog(directory: paths.log), journal: TrashJournal(file: paths.trashJournal), helper: helper)
    }

    /// Sample data: nothing is read from or written to the disk.
    public static func demo() -> AppContext {
        memory(env: .demo())
    }

    /// For tests: a stand-in system, with settings, log and journal kept in memory. What a
    /// clean moves to the Trash goes to ".Trash" inside the stand-in home, never the real one.
    public static func fixture(
        home: URL, root: URL? = nil, running: Set<String> = [], tools: [URL] = [],
        helper: any PrivilegedHelper = UnavailableHelper()
    ) -> AppContext {
        memory(env: .fixture(home: home, root: root, running: running, tools: tools), helper: helper,
               moveToTrash: CleanEngine.fixtureTrash(home: home))
    }

    private static func memory(
        env: SystemEnvironment, helper: any PrivilegedHelper = UnavailableHelper(),
        moveToTrash: (@Sendable (URL) throws -> URL)? = nil
    ) -> AppContext {
        AppContext(
            env: env, paths: AppPaths(support: env.home.appendingPathComponent("Library/Application Support/Sauber")),
            settings: SettingsStore(file: nil), log: ActivityLog(directory: nil), journal: TrashJournal(file: nil),
            helper: helper, moveToTrash: moveToTrash)
    }
}
