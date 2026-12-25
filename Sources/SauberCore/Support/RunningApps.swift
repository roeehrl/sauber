import AppKit
import Darwin
import Foundation

/// Which apps are open right now, read from the list of running programs.
///
/// `NSWorkspace.runningApplications` only changes while the main thread runs an event loop.
/// The `sauber` command has none, so there it would show the apps that were open at the
/// first look for as long as the command runs. This asks the kernel instead: the answer is
/// new every time, on any thread, and never waits for the main one.
public enum RunningApps {
    /// The bundle IDs of the apps the user has open.
    public static func bundleIDs() -> Set<String> {
        guard let programs = userPrograms() else {
            // Without a list of programs, what macOS last told this process is the next best.
            return Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        }
        return known.bundleIDs(of: programs)
    }

    /// The app a program is the main program of, or nil when it is something else: a
    /// command-line tool, a helper inside an app's frameworks, an app in the iOS Simulator.
    static func app(ofProgram path: String) -> String? {
        if let place = path.range(of: ".app/Contents/MacOS/", options: .backwards) {
            let app = path[..<place.lowerBound] + ".app"
            // The browsers' and Electron's helper processes are small apps in here.
            return app.contains(".app/Contents/Frameworks/") ? nil : String(app)
        }
        // An iPhone or iPad app on the Mac: "Name.app/Wrapper/Name.app/Name".
        if path.contains(".app/Wrapper/"), let place = path.range(of: ".app/", options: .backwards),
           !path[place.upperBound...].contains("/") {
            return path[..<place.lowerBound] + ".app"
        }
        return nil
    }

    static func bundleID(ofApp app: String) -> String? {
        for plist in ["/Contents/Info.plist", "/Info.plist"] {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: app + plist)),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let id = info["CFBundleIdentifier"] as? String, !id.isEmpty
            else { continue }
            return id
        }
        return nil
    }

    // MARK: - Programs

    /// A running program. A process ID is used again after a while, and a process can turn
    /// into another program, so the ID alone does not say which program it is.
    fileprivate struct Program: Hashable {
        var pid: pid_t
        var startSeconds: Int
        var startMicroseconds: Int32
        var name: String
    }

    private static let known = KnownPrograms()

    /// Every program of this user, or nil if the kernel does not say.
    private static func userPrograms() -> [Program]? {
        var request: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: geteuid())]
        let stride = MemoryLayout<kinfo_proc>.stride
        // Programs can start between the two calls, so there is room to spare and a few tries.
        for _ in 0..<5 {
            var size = 0
            guard sysctl(&request, u_int(request.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 128)
            size = list.count * stride
            guard sysctl(&request, u_int(request.count), &list, &size, nil, 0) == 0 else {
                if errno == ENOMEM { continue }
                return nil
            }
            guard size > 0 else { return nil }
            return list.prefix(size / stride).compactMap { info in
                let process = info.kp_proc
                guard process.p_pid > 0, Int32(process.p_stat) != SZOMB else { return nil }
                let start = process.p_un.__p_starttime
                let name = withUnsafeBytes(of: process.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                return Program(
                    pid: process.p_pid, startSeconds: Int(start.tv_sec), startMicroseconds: start.tv_usec, name: name)
            }
        }
        return nil
    }

    /// The file a program was started from.
    fileprivate static func path(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        // An app that was updated while open has no file any more. How it was started is
        // still known.
        guard length > 0 else { return startedWith(pid).first }
        let path = String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
        // Some apps are started by a script. The program is then the shell, and the script
        // is the first thing it was given.
        if shells.contains(path), let script = startedWith(pid).dropFirst(2).first(where: { !$0.hasPrefix("-") }),
           app(ofProgram: script) != nil {
            return script
        }
        return path
    }

    private static let shells: Set<String> = ["/bin/sh", "/bin/bash", "/bin/zsh", "/bin/dash", "/bin/ksh"]

    /// The path a program was started with, followed by its first few arguments.
    private static func startedWith(_ pid: pid_t) -> [String] {
        var request: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&request, u_int(request.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, u_int(request.count), &bytes, &size, nil, 0) == 0 else { return [] }
        // The number of arguments, the path, then the arguments and the environment, each
        // ending in a zero.
        let countSize = MemoryLayout<Int32>.size
        guard size > countSize else { return [] }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        return bytes[countSize..<size].split(separator: 0, maxSplits: 6, omittingEmptySubsequences: true)
            .prefix(min(max(count, 0), 5) + 1)
            .map { String(decoding: $0, as: UTF8.self) }
    }
}

/// What was found out about the programs that are running, so that asking again only looks
/// at the new ones. A Mac runs hundreds of programs and a scan asks many times.
private final class KnownPrograms: @unchecked Sendable {
    private let lock = NSLock()
    /// The app of each program, nil for a program that is not an app.
    private var apps: [RunningApps.Program: String?] = [:]
    private var bundleIDs: [String: String] = [:]

    func bundleIDs(of programs: [RunningApps.Program]) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return autoreleasepool {
            // A program can become another one just after it starts, so what is found out
            // about a young one is not kept.
            let settled = Int(Date().timeIntervalSince1970) - 10
            var now: [RunningApps.Program: String?] = [:]
            var out = Set<String>()
            for program in programs {
                let app: String?
                if let seen = apps[program] {
                    app = seen
                    now[program] = .some(seen)
                } else if let path = RunningApps.path(of: program.pid) {
                    app = RunningApps.app(ofProgram: path)
                    if program.startSeconds < settled { now[program] = .some(app) }
                } else {
                    app = nil
                }
                guard let app else { continue }
                if let id = bundleIDs[app] {
                    out.insert(id)
                } else if let id = RunningApps.bundleID(ofApp: app) {
                    bundleIDs[app] = id
                    out.insert(id)
                }
            }
            // Only what is still running is kept.
            apps = now
            return out
        }
    }
}
