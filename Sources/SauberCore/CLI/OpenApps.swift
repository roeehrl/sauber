import Darwin
import Foundation
import Synchronization

/// Which apps are open, for a program that is not an app itself.
///
/// AppKit keeps its list of open apps up to date only in a program with an `NSApplication`.
/// In the `sauber` command and the weekly scan it stays as it was when it was first asked
/// for, at the start of the scan. An app opened after that would look closed to the clean
/// that follows, so the running programs themselves are asked as well.
public enum OpenApps {
    /// `env` with a list of open apps that is made anew each time it is asked for. `programs`
    /// lists the files the running programs were started from. What `env` says itself still
    /// counts too: one that says an app is open is enough to leave its files alone.
    static func upToDate(
        _ env: SystemEnvironment, programs: @escaping @Sendable () -> [String] = { runningPrograms() }
    ) -> SystemEnvironment {
        let known = env.runningBundleIDs
        let names = Names()
        var env = env
        env.runningBundleIDs = {
            var open = known()
            for app in Set(programs().compactMap(app(of:))) {
                if let id = names.bundleID(of: app) { open.insert(id) }
            }
            return open
        }
        return env
    }

    /// The app whose own program this is. Nil for a tool that only lies somewhere inside an
    /// app: a build with Xcode's compiler does not mean that Xcode is open.
    static func app(of program: String) -> String? {
        var parts = program.split(separator: "/", omittingEmptySubsequences: true)
        guard program.hasPrefix("/"), parts.count > 1 else { return nil }
        parts.removeLast()
        // "X.app/Contents/MacOS/X", or "X.app/X" for an app made for iPhone or iPad.
        if parts.suffix(2) == ["Contents", "MacOS"] { parts.removeLast(2) }
        guard let app = parts.last, app.lowercased().hasSuffix(".app") else { return nil }
        return "/" + parts.joined(separator: "/")
    }

    /// The files the running programs were started from.
    private static func runningPrograms() -> [String] {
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

    /// The bundle IDs of apps already looked at. An app keeps its ID, and a clean asks often.
    private final class Names: Sendable {
        private let known = Mutex<[String: String]>([:])

        func bundleID(of app: String) -> String? {
            if let id = known.withLock({ $0[app] }) { return id }
            let folder = URL(fileURLWithPath: app)
            for place in ["Contents/Info.plist", "Info.plist"] {
                let info = NSDictionary(contentsOf: folder.appendingPathComponent(place))
                guard let id = info?["CFBundleIdentifier"] as? String else { continue }
                known.withLock { $0[app] = id }
                return id
            }
            return nil
        }
    }
}

extension AppContext {
    /// The real thing for a program without a window: the `sauber` command and the weekly
    /// scan. Unlike `live`, it does not count on AppKit to notice which apps are opened.
    public static func commandLine(helper: any PrivilegedHelper) -> AppContext {
        let live = AppContext.live(helper: helper)
        return AppContext(
            env: OpenApps.upToDate(live.env), paths: live.paths, settings: live.settings, log: live.log,
            journal: live.journal, helper: live.helper)
    }
}
