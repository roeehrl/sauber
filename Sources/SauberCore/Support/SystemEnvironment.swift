import Darwin
import Foundation

/// Where Sauber is looking: the home folder, the root of the disk, which apps are running,
/// what time it is. Scanners take one of these and never reach for the real system on their
/// own, so tests can point them at a folder of fixtures.
public struct SystemEnvironment: Sendable {
    public var home: URL
    /// Which Sauber this is: what the App Store's may not do is asked of this.
    public var edition: Edition = .direct
    /// "/" on a real system. In tests, a folder that stands in for it: absolute paths in
    /// rules are resolved below it.
    public var root: URL
    /// The app is showing sample data; nothing is read from or changed on the disk.
    public var isDemo: Bool
    /// The sample data is of a Mac with development tools, not of an ordinary one.
    public var isDeveloperDemo = false
    /// Where command-line tools are looked up, in order.
    public var toolDirectories: [URL]
    public var runningBundleIDs: @Sendable () -> Set<String>
    public var now: @Sendable () -> Date
    /// The volume a path is on, given the device number the file system reports for it.
    /// Tests put a stand-in here, so a folder can pass for a mounted disk.
    public var volume: @Sendable (_ path: String, _ device: Int32) -> Int32

    public init(
        home: URL,
        root: URL = URL(fileURLWithPath: "/"),
        isDemo: Bool = false,
        toolDirectories: [URL] = [],
        runningBundleIDs: @escaping @Sendable () -> Set<String> = { [] },
        now: @escaping @Sendable () -> Date = { Date() },
        volume: @escaping @Sendable (_ path: String, _ device: Int32) -> Int32 = { $1 }
    ) {
        self.home = home.standardizedFileURL
        self.root = root.standardizedFileURL
        self.isDemo = isDemo
        self.toolDirectories = toolDirectories
        self.runningBundleIDs = runningBundleIDs
        self.now = now
        self.volume = volume
    }

    /// The Mac Sauber is running on.
    public static func live(edition: Edition = .current) -> SystemEnvironment {
        // In the sandbox "home" is the app's container. What is cleaned is the person's.
        let home = edition == .appStore ? Edition.realHome() : FileManager.default.homeDirectoryForCurrentUser
        // An app from the App Store starts no other program, so it has none to find.
        let dirs = !edition.has(.tools) ? [] : [
            "/usr/bin", "/bin", "/usr/sbin", "/sbin", "/opt/homebrew/bin", "/usr/local/bin",
            home.path + "/.local/bin", home.path + "/.cargo/bin", home.path + "/go/bin",
            home.path + "/.bun/bin", home.path + "/Library/pnpm",
        ].map { URL(fileURLWithPath: $0) }
        var env = SystemEnvironment(
            home: home,
            toolDirectories: dirs,
            runningBundleIDs: { RunningApps.bundleIDs() }
        )
        env.edition = edition
        return env
    }

    /// A stand-in system for tests: `home` (and `root`, if given) are folders of fixtures.
    public static func fixture(
        home: URL, root: URL? = nil, running: Set<String> = [], tools: [URL] = [], now: Date = Date()
    ) -> SystemEnvironment {
        SystemEnvironment(
            home: home, root: root ?? home.deletingLastPathComponent(), toolDirectories: tools,
            runningBundleIDs: { running }, now: { now }
        )
    }

    /// Sample data only: for the demo, screenshots and previews.
    /// Without `developer` it is the Mac most people have, with nothing of a developer's.
    public static func demo(developer: Bool = false) -> SystemEnvironment {
        var env = SystemEnvironment(home: URL(fileURLWithPath: "/Users/you"), isDemo: true)
        env.isDeveloperDemo = developer
        env.edition = .current
        return env
    }

    /// The real startup disk, not a stand-in.
    public var isRealRoot: Bool { root.path == "/" }

    /// "~/Library/Caches" → a URL below `home`; "/Library/Caches" → a URL below `root`.
    public func expand(_ path: String) -> URL {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))) }
        if path.hasPrefix("/") {
            return isRealRoot ? URL(fileURLWithPath: path) : root.appendingPathComponent(String(path.dropFirst()))
        }
        return home.appendingPathComponent(path)
    }

    /// A path as Sauber shows it: below home it starts with "~/".
    public func display(_ url: URL) -> String {
        let p = url.standardizedFileURL.path
        let h = home.path
        if p == h { return "~" }
        if p.hasPrefix(h + "/") { return "~" + p.dropFirst(h.count) }
        if !isRealRoot, p.hasPrefix(root.path + "/") { return String(p.dropFirst(root.path.count)) }
        return p
    }

    /// The volume the thing at `url` is on, or nil when nothing is there. For a folder
    /// another disk is mounted on, that is the other disk. A link is not followed.
    public func volume(of url: URL) -> Int32? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return volume(url.path, Int32(st.st_dev))
    }

    /// The path of a command-line tool, if it is installed.
    public func tool(_ name: String) -> URL? {
        guard !name.contains("/") else { return nil }
        for dir in toolDirectories {
            let url = dir.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    public func isRunning(_ bundleID: String) -> Bool {
        runningBundleIDs().contains(bundleID)
    }
}
