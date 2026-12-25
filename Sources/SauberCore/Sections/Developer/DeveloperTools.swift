import Darwin
import Foundation

/// Runs the read-only questions the Developer scan asks of command-line tools: where a
/// cache is, which simulators exist, what Docker holds. Nothing here changes anything.
struct DeveloperTools: Sendable {
    let env: SystemEnvironment

    /// Whether a tool is installed.
    func has(_ name: String) -> Bool {
        env.tool(name) != nil
    }

    /// What a tool printed, or nil when it is not installed, could not start, took too
    /// long or ended with an error. In the demo nothing is ever started.
    func run(_ name: String, _ arguments: [String], timeout: TimeInterval = 10) async -> ProcessOutput? {
        guard let output = await attempt(name, arguments, timeout: timeout), output.ok else { return nil }
        return output
    }

    /// The same, but an answer that ended with an error is handed back too, so the caller
    /// can tell "said no" from "did not answer". Tools run in "/", as they do when the
    /// clean engine of an app opened from the Finder starts them: some answer differently
    /// inside a project.
    func attempt(_ name: String, _ arguments: [String], timeout: TimeInterval = 10) async -> ProcessOutput? {
        guard !env.isDemo, let exe = env.tool(name) else { return nil }
        return try? await ProcessRunner.run(
            exe, arguments, environment: Self.environment(env), currentDirectory: URL(fileURLWithPath: "/"),
            timeout: timeout)
    }

    /// The folder a tool names on the last line it prints (`go env GOCACHE`, `uv cache dir`),
    /// or nil when it gives no usable answer.
    func folder(_ name: String, _ arguments: [String]) async -> URL? {
        // A tool that has not been used for a while can take a few seconds to start.
        guard let output = await run(name, arguments, timeout: 15) else { return nil }
        let line = output.text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty }
        guard let line, line.hasPrefix("/"), !line.contains("..") else { return nil }
        return URL(fileURLWithPath: line).standardizedFileURL
    }

    /// The environment tools run in: this process's own, with the home folder Sauber is
    /// looking at and the tool folders on the PATH. Scripts such as npm and pnpm start
    /// `node` by name, and an app opened from the Finder has only the system folders there.
    static func environment(_ env: SystemEnvironment) -> [String: String] {
        var values = ProcessInfo.processInfo.environment
        values["HOME"] = env.home.path
        values["PATH"] = path(env, current: values["PATH"])
        // A question must not turn into a download: Corepack fetches a missing pnpm or Yarn,
        // and Homebrew updates itself, unless told not to.
        values["COREPACK_ENABLE_NETWORK"] = "0"
        values["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        return values
    }

    static func path(_ env: SystemEnvironment, current: String?) -> String {
        var parts = env.toolDirectories.map(\.path)
        for part in (current ?? "").split(separator: ":").map(String.init) where !parts.contains(part) {
            parts.append(part)
        }
        return parts.joined(separator: ":")
    }
}

/// The programs that are running: their command lines and the files they were started from. Used to leave alone what a
/// running tool is using: a Gradle daemon's cache, the version of an agent that is open.
enum RunningCommands {
    /// The command line of every process and the path of the file it runs, or nil when the
    /// list cannot be read. The path is needed beside the command line because a program
    /// started by name ("claude") does not say there which of its versions it is. A stand-in
    /// system for tests has no processes of its own.
    static func list(_ env: SystemEnvironment) async -> [String]? {
        guard !env.isDemo else { return [] }
        guard env.isRealRoot else { return [] }
        let ps = URL(fileURLWithPath: "/bin/ps")
        guard let output = try? await ProcessRunner.run(ps, ["-axww", "-o", "args="], timeout: 30), output.ok else {
            return nil
        }
        return output.text.split(whereSeparator: \.isNewline).map(String.init) + programPaths()
    }

    /// The files the running programs were started from, with links followed.
    private static func programPaths() -> [String] {
        let expected = proc_listallpids(nil, 0)
        guard expected > 0 else { return [] }
        // Room to spare for programs that start in between.
        var pids = [pid_t](repeating: 0, count: Int(expected) + 256)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard count > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return pids.prefix(Int(count)).compactMap { pid in
            let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : nil
        }
    }

    static let gradleDaemonMarker = "org.gradle.launcher.daemon.bootstrap.GradleDaemon"

    static func hasGradleDaemon(_ commands: [String]) -> Bool {
        commands.contains { $0.contains(gradleDaemonMarker) }
    }

    /// Whether a running program was started from `folder` or names it in its arguments.
    static func uses(_ folder: URL, in commands: [String]) -> Bool {
        let prefix = folder.standardizedFileURL.path
        return commands.contains { $0.contains(prefix + "/") || $0.hasSuffix(prefix) || $0.contains(prefix + " ") }
    }

    /// Whether a program with this name is running, whatever folder it was started from.
    static func hasProgram(_ name: String, in commands: [String]) -> Bool {
        commands.contains { line in
            let program = line.split(separator: " ", maxSplits: 1).first.map(String.init) ?? line
            return program == name || program.hasSuffix("/" + name)
        }
    }
}

/// The names of the apps the Developer rules wait for.
enum DeveloperApps {
    static let xcode = "com.apple.dt.Xcode"
    static let codex = "com.openai.codex"

    static func name(_ bundleID: String) -> String {
        let known = [
            "com.apple.dt.Xcode": "Xcode", "com.google.android.studio": "Android Studio",
            "com.jetbrains.intellij": "IntelliJ IDEA", "com.jetbrains.intellij.ce": "IntelliJ IDEA",
            "com.apple.iphonesimulator": "Simulator", "com.openai.codex": "Codex", "com.docker.docker": "Docker",
        ]
        return known[bundleID] ?? bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }

    /// "Xcode is open" for the first of `bundleIDs` that is running, or nil.
    static func blocked(_ bundleIDs: [String], _ env: SystemEnvironment) -> String? {
        bundleIDs.first { env.isRunning($0) }.map { "\(name($0)) is open" }
    }
}

/// Sizes as Docker prints them: "7.519GB", "81.9kB", "0B". Docker counts in thousands.
enum DockerSize {
    static func bytes(_ text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        // "7.519GB (39%)" and "1.2MB (virtual 80MB)" carry the size first.
        let first = trimmed.split(separator: " ").first.map(String.init) ?? trimmed
        let digits = first.prefix { $0.isNumber || $0 == "." }
        guard !digits.isEmpty, let value = Double(digits) else { return nil }
        let unit = first.dropFirst(digits.count).lowercased()
        let factor: Double
        switch unit {
        case "b", "": factor = 1
        case "kb": factor = 1e3
        case "mb": factor = 1e6
        case "gb": factor = 1e9
        case "tb": factor = 1e12
        case "kib": factor = 1024
        case "mib": factor = 1024 * 1024
        case "gib": factor = 1024 * 1024 * 1024
        default: return nil
        }
        return Int64((value * factor).rounded())
    }
}

/// The paths the user excluded in Settings, as the Developer scanners need them. The clean
/// engine refuses to remove an excluded path itself, but it cannot see what a tool's own
/// command removes, so the scan has to leave out every command that would reach one.
struct DeveloperExclusions: Sendable {
    private let paths: [String]

    init(env: SystemEnvironment, settings: SauberSettings) {
        self.init(settings.exclusions.map { env.expand($0) })
    }

    init(_ urls: [URL]) {
        paths = urls.map { Self.key($0.path) }
    }

    /// Mac disks ignore case by default, so paths are compared without it.
    private static func key(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path.lowercased()
    }

    /// `path` is excluded, or lies in something that is.
    func covers(_ path: String) -> Bool {
        guard !paths.isEmpty else { return false }
        let p = Self.key(path)
        return paths.contains { p == $0 || p.hasPrefix($0 + "/") }
    }

    func covers(_ url: URL) -> Bool { covers(url.path) }

    /// Something excluded lies inside `path`.
    func liesInside(_ path: String) -> Bool {
        guard !paths.isEmpty else { return false }
        let p = Self.key(path)
        return paths.contains { $0.hasPrefix(p + "/") }
    }

    /// Removing `path` would remove something excluded.
    func touches(_ path: String) -> Bool { covers(path) || liesInside(path) }
    func touches(_ url: URL) -> Bool { touches(url.path) }
}

/// Small helpers the Developer scanners share.
public enum DeveloperPaths {
    /// Folders in `~/Library` whose contents the Developer section lists. Another section
    /// that walks `~/Library/Caches` should leave these out, or they are counted twice.
    public static let claimedLibraryFolders: [String] = [
        "~/Library/Caches/go-build", "~/Library/Caches/CocoaPods", "~/Library/Caches/ms-playwright",
        "~/Library/Caches/Homebrew", "~/Library/Caches/Yarn", "~/Library/pnpm/store",
        "~/Library/Developer/Xcode/DerivedData", "~/Library/Developer/CoreSimulator/Devices",
        "~/Library/Developer/Xcode/iOS DeviceSupport", "~/Library/Developer/Xcode/watchOS DeviceSupport",
        "~/Library/Developer/Xcode/tvOS DeviceSupport", "~/Library/Developer/Xcode/visionOS DeviceSupport",
    ]

    /// Whether `url` is `folder` or lies below it.
    static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let a = url.standardizedFileURL.path, b = folder.standardizedFileURL.path
        return a == b || a.hasPrefix(b + "/")
    }

    /// The part that empties a folder and keeps the folder itself. When something excluded
    /// lies inside, only what is beside it goes. Nil when nothing is left to remove.
    ///
    /// Whether caches are deleted or go to the Trash is the clean engine's business.
    static func emptying(
        _ folder: URL, id: String, title: String, exclusions: DeveloperExclusions, measure: FSMeasure? = nil,
        requiresClosedApps: [String] = []
    ) -> DeveloperPart? {
        guard !exclusions.covers(folder) else { return nil }
        var paths = [folder], method = CleanMethod.deleteContents
        var size = measure
        if exclusions.liesInside(folder.path) {
            paths = FSScan.children(folder).filter { !exclusions.touches($0) }
            method = .delete
            size = nil
        }
        let found = size ?? paths.reduce(FSMeasure.zero) { var m = $0; m.add(FSScan.measure($1)); return m }
        guard found.bytes > 0, found.files > 0 else { return nil }
        return DeveloperPart(
            id: id, title: title, paths: paths, method: method, bytes: found.bytes, items: found.files,
            modified: found.newest, requiresClosedApps: requiresClosedApps)
    }
}
