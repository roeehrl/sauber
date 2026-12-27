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

/// The programs that are running: their command lines, the files they were started from and
/// the folders they work in. Used to leave alone what a running tool is using: a Gradle
/// daemon's cache, the version of an agent that is open, the environment a server runs from.
enum RunningCommands {
    /// The command line of every process, the path of the file it runs and the folder it
    /// works in (with a "/" at the end), or nil when the list cannot be read. The path is
    /// needed beside the command line because a program started by name ("claude") does not
    /// say there which of its versions it is. A stand-in system for tests has no processes
    /// of its own.
    static func list(_ env: SystemEnvironment) async -> [String]? {
        guard !env.isDemo else { return [] }
        guard env.isRealRoot else { return [] }
        let ps = URL(fileURLWithPath: "/bin/ps")
        guard let output = try? await ProcessRunner.run(ps, ["-axww", "-o", "pid=,args="], timeout: 30), output.ok else {
            return nil
        }
        var found = programPaths()
        for line in output.text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2, let pid = pid_t(parts[0]) else { continue }
            let arguments = String(parts[1])
            found.append(arguments)
            found += openDisks(pid)
            guard let folder = workingFolder(pid), folder != "/" else { continue }
            found.append(folder + "/")
            found += relativePaths(in: arguments, folder: folder)
        }
        return found
    }

    /// The full paths of what a command line names relative to the folder it was started in:
    /// ".venv/bin/python server.py" run in "/p" gives "/p/.venv/bin/python".
    static func relativePaths(in arguments: String, folder: String) -> [String] {
        arguments.split(separator: " ", maxSplits: 8).prefix(8).compactMap { word in
            guard word.contains("/"), !word.hasPrefix("/"), !word.hasPrefix("-"), !word.contains("://") else { return nil }
            return URL(fileURLWithPath: folder).appendingPathComponent(String(word)).standardizedFileURL.path
        }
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

    /// The disk images a program has open. A virtual machine that Apple's own framework
    /// runs names its disk nowhere on a command line; the open file is the one sign of it.
    /// Empty when macOS does not say (another user's program).
    private static func openDisks(_ pid: pid_t) -> [String] {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        // Room to spare for files opened in between.
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 16)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return [] }
        var out: [String] = []
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let length = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, length) == length else { continue }
            let path = withUnsafeBytes(of: &info.pvip.vip_path) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if isDisk(path) { out.append(path) }
        }
        return out
    }

    /// Whether an open file is the disk of a virtual machine or an emulator, by its name.
    /// Programs and the system keep files with such names open too, in their own folders.
    static func isDisk(_ path: String) -> Bool {
        guard path.hasPrefix("/Users/") || path.hasPrefix("/Volumes/") else { return false }
        guard !path.contains(".app/") else { return false }
        let name = FSScan.lastName(path).lowercased()
        if ["datadisk", "diffdisk", "basedisk"].contains(name) { return true }
        let ext = name.split(separator: ".").last.map(String.init) ?? ""
        return name.contains(".") && ["img", "qcow2", "qcow", "vmdk", "vdi", "vhd", "vhdx", "hdd", "hds", "raw"].contains(ext)
    }

    /// The folder a program works in, or nil when macOS does not say (another user's).
    private static func workingFolder(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.hasPrefix("/") ? path : nil
    }

    /// What background jobs are set up to start, running now or not: the commands and
    /// folders in the LaunchAgents and LaunchDaemons property lists.
    static func backgroundJobs(_ env: SystemEnvironment) -> [String] {
        guard !env.isDemo else { return [] }
        var out: [String] = []
        for folder in ["~/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"] {
            for file in FSScan.children(env.expand(folder)) where file.pathExtension == "plist" {
                guard let data = try? Data(contentsOf: file),
                      let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                else { continue }
                if let program = job["Program"] as? String { out.append(program) }
                let arguments = job["ProgramArguments"] as? [String] ?? []
                if !arguments.isEmpty { out.append(arguments.joined(separator: " ")) }
                if let folder = job["WorkingDirectory"] as? String {
                    out.append(folder + "/")
                    out += relativePaths(in: arguments.joined(separator: " "), folder: folder)
                }
            }
        }
        return out
    }

    static let gradleDaemonMarker = "org.gradle.launcher.daemon.bootstrap.GradleDaemon"
    /// What only the command line of a build in progress shows: the program that waits for
    /// the daemon, or a worker the daemon started. An idle daemon has none of these beside it.
    private static let gradleBuildMarkers = [
        "gradle-wrapper.jar", "org.gradle.wrapper.GradleWrapperMain", "org.gradle.launcher.GradleMain",
        "org.gradle.process.internal.worker.GradleWorkerMain",
    ]

    static func hasGradleDaemon(_ commands: [String]) -> Bool {
        commands.contains { $0.contains(gradleDaemonMarker) }
    }

    static func hasGradleBuild(_ commands: [String]) -> Bool {
        commands.contains { line in gradleBuildMarkers.contains { line.contains($0) } }
    }

    /// The running Gradle daemons, one per version: "…/bin/java … GradleDaemon 8.14.9". The
    /// version becomes part of a path, so only a plain one passes.
    static func gradleDaemons(_ commands: [String]) -> [(version: String, java: String)] {
        var found: [(version: String, java: String)] = []
        for line in commands {
            guard let marker = line.range(of: gradleDaemonMarker + " ") else { continue }
            let version = String(line[marker.upperBound...].prefix { $0 != " " })
            let plain = !version.isEmpty && !version.contains("..")
                && version.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-+".contains($0)) }
            guard plain, !found.contains(where: { $0.version == version }) else { continue }
            let java = line.range(of: "/bin/java ").map { String(line[..<$0.lowerBound]) } ?? ""
            found.append((version, java))
        }
        return found
    }

    /// Whether a running program was started from `folder` or names it in its arguments.
    static func uses(_ folder: URL, in commands: [String]) -> Bool {
        CommandText(commands).names(folder)
    }

    /// Whether a program with this name is running, whatever folder it was started from.
    static func hasProgram(_ name: String, in commands: [String]) -> Bool {
        commands.contains { line in
            let words = line.split(separator: " ", maxSplits: 2).prefix(2)
            // The second word counts too: agents written in JavaScript run as "node
            // /opt/homebrew/bin/gemini". So does the end of the line, because the path of a
            // program can have spaces in it.
            return words.first.map { $0 == name } ?? false
                || words.contains { $0.hasSuffix("/" + name) } || line.hasSuffix("/" + name)
        }
    }
}

/// Many command lines as one text, to look hundreds of folders up in thousands of lines
/// quickly.
struct CommandText: Sendable {
    private let bytes: [UInt8]

    init(_ commands: [String]) {
        bytes = Array(commands.joined(separator: "\n").lowercased().utf8)
    }

    /// Whether a line names `folder` or something in it. Mac disks ignore case by default,
    /// so this does too.
    func names(_ folder: URL) -> Bool {
        let path = Array(folder.standardizedFileURL.path.lowercased().utf8)
        guard path.count > 1, bytes.count >= path.count else { return false }
        return bytes.withUnsafeBytes { text in
            path.withUnsafeBytes { wanted in
                guard let start = text.baseAddress, let needle = wanted.baseAddress else { return false }
                var from = 0
                while from + path.count <= text.count,
                      let hit = memmem(start + from, text.count - from, needle, path.count) {
                    let end = start.distance(to: UnsafeRawPointer(hit)) + path.count
                    // "/p/app" must not be found in "/p/app-two".
                    if end == text.count || Self.ends.contains(text[end]) { return true }
                    from = end
                }
                return false
            }
        }
    }

    /// What may follow a path that ends there: / space line break " ' : ; , )
    private static let ends: Set<UInt8> = [0x2F, 0x20, 0x0A, 0x22, 0x27, 0x3A, 0x3B, 0x2C, 0x29]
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
            "com.utmapp.UTM": "UTM", "com.parallels.desktop.console": "Parallels Desktop", "com.vmware.fusion": "VMware Fusion",
            "org.virtualbox.app.VirtualBox": "VirtualBox", "codes.rambo.VirtualBuddy": "VirtualBuddy",
        ]
        return known[bundleID] ?? bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }

    /// "Xcode is open" for the first of `bundleIDs` that is running, or nil.
    static func blocked(_ bundleIDs: [String], _ env: SystemEnvironment) -> String? {
        bundleIDs.first { env.isRunning($0) }.map { L("\(name($0)) is open") }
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
        "~/Library/Caches/Yarn", "~/Library/pnpm/store",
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
