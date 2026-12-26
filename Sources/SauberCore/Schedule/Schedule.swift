import Foundation
import ServiceManagement
import Synchronization

/// Why the schedule or the login item could not be changed.
public enum ScheduleError: Error, Sendable, Equatable, CustomStringConvertible {
    case notInAppBundle
    case commandMissing(String)
    case appWillMove
    case cannotWrite(String)
    case cannotRemove(String)
    case launchctl(String)

    public var description: String {
        switch self {
        case .notInAppBundle: L("Sauber is not running from its app, so nothing was changed")
        case .commandMissing(let path): L("The scan command is missing from the app: \(path)")
        case .appWillMove: L("macOS is running Sauber from a temporary place. Move it to the Applications folder and open it again, then set the schedule")
        case .cannotWrite(let why): L("The schedule could not be saved: \(why)")
        case .cannotRemove(let why): L("The schedule could not be removed: \(why)")
        case .launchctl(let why): L("macOS did not accept the schedule: \(why)")
        }
    }
}

/// "Open Sauber at login".
public enum LoginItem {
    public static var isEnabled: Bool {
        isTheApp && !SauberBundle.showsSampleData && SMAppService.mainApp.status == .enabled
    }

    /// Adds Sauber to the user's login items or takes it out. Throws when this is not the
    /// app itself, or when macOS refuses.
    public static func setEnabled(_ on: Bool) throws {
        // Sample data: the switch moves and nothing is registered.
        guard !SauberBundle.showsSampleData else { return }
        guard isTheApp else { throw ScheduleError.notInAppBundle }
        let service = SMAppService.mainApp
        if on {
            guard service.status != .enabled else { return }
            try service.register()
        } else {
            guard service.status == .enabled || service.status == .requiresApproval else { return }
            try service.unregister()
        }
    }

    /// Only the app can be a login item: not the command inside it, not a build folder, not
    /// some other app that runs this code.
    private static var isTheApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && SauberBundle.url != nil
    }
}

/// The weekly scan that runs without the app being open: a launch agent in
/// ~/Library/LaunchAgents that starts the app's own program with an option that has it scan
/// without a window. macOS then takes the scan for what it is, Sauber: it has the Full Disk
/// Access the user gave the app, and its notifications carry Sauber's name.
public enum ScheduledScan {
    /// What the app's program is started with for the weekly scan.
    public static let option = "--scheduled-scan"
    /// The same scan as the `sauber` command knows it.
    public static let command = ["scan", "--scheduled"]

    /// Whether the launch agent is in place and launchd knows it.
    public static var isInstalled: Bool {
        ScheduleInstaller.live().isInstalled
    }

    /// Installs, changes or removes the schedule so it matches the settings. Throws, and
    /// changes nothing, when Sauber is not running from its app.
    public static func apply(_ settings: SauberSettings) throws {
        try ScheduleInstaller.live().apply(settings)
    }

    /// "Sundays at 10:00"
    public static func summary(_ settings: SauberSettings) -> String {
        let days = [L("Sundays"), L("Mondays"), L("Tuesdays"), L("Wednesdays"), L("Thursdays"), L("Fridays"), L("Saturdays")]
        let day = days[ScheduleInstaller.launchdWeekday(settings)]
        let time = String(format: "%02d", ScheduleInstaller.hour(settings)) + ":00"
        return L("\(day) at \(time)")
    }
}

/// Writes, loads and removes the weekly scan's launch agent. The work behind
/// `ScheduledScan`, with the places it touches passed in so tests can point it at fixtures.
public struct ScheduleInstaller: Sendable {
    public var env: SystemEnvironment
    /// The Sauber.app whose program the schedule runs. Nil outside the app.
    public var appBundle: URL?
    public var userID: UInt32
    /// `launchctl`, or nil where launchd must not be touched (tests).
    public var launchctl: URL?
    /// Asks the user, once, to allow Sauber's notifications: the weekly scan says what it
    /// found with one, and when it runs nobody may be there to answer.
    public var askForNotifications: @Sendable () -> Void

    public init(
        env: SystemEnvironment, appBundle: URL?, userID: UInt32, launchctl: URL?,
        askForNotifications: (@Sendable () -> Void)? = nil
    ) {
        self.askForNotifications = askForNotifications ?? { UserNotifier.askPermission(env: env) }
        self.env = env
        self.appBundle = appBundle
        self.userID = userID
        self.launchctl = launchctl
    }

    /// The real thing: the user's own LaunchAgents folder and launchd. Only Sauber.app
    /// counts as the app, and a copy started to show sample data changes nothing.
    public static func live() -> ScheduleInstaller {
        ScheduleInstaller(
            env: SauberBundle.showsSampleData ? .demo() : .live(), appBundle: SauberBundle.url, userID: getuid(),
            launchctl: URL(fileURLWithPath: "/bin/launchctl"))
    }

    /// The launch agent's file.
    public var plistURL: URL {
        env.home.appendingPathComponent("Library/LaunchAgents/\(AppInfo.scheduleLabel).plist")
    }

    /// The program the schedule runs: the app's own.
    public var program: URL? {
        appBundle?.appendingPathComponent("Contents/MacOS/Sauber")
    }

    /// The user's launchd domain and the job in it.
    private var domain: String { "gui/\(userID)" }
    private var target: String { "gui/\(userID)/\(AppInfo.scheduleLabel)" }

    /// The settings count Sunday as 1; launchd counts it as 0.
    public static func launchdWeekday(_ settings: SauberSettings) -> Int {
        min(max(settings.scheduleWeekday, 1), 7) - 1
    }

    public static func hour(_ settings: SauberSettings) -> Int {
        min(max(settings.scheduleHour, 0), 23)
    }

    /// What the launch agent says: run the app's program for the weekly scan once a week.
    public func propertyList(_ settings: SauberSettings, program: URL) -> [String: Any] {
        [
            "Label": AppInfo.scheduleLabel,
            "ProgramArguments": [program.path, ScheduledScan.option],
            "StartCalendarInterval": [
                "Weekday": Self.launchdWeekday(settings), "Hour": Self.hour(settings), "Minute": 0,
            ],
            "RunAtLoad": false,
            "ProcessType": "Background",
            // Lets macOS show the job under Sauber's name in Login Items.
            "AssociatedBundleIdentifiers": [AppInfo.bundleID],
        ]
    }

    public func plistData(_ settings: SauberSettings, program: URL) throws -> Data {
        try PropertyListSerialization.data(
            fromPropertyList: propertyList(settings, program: program), format: .xml, options: 0)
    }

    /// True when Sauber's launch agent is in place, it starts the scan the way this version
    /// does, the program it runs is still there (the app may have been moved since) and,
    /// where launchd can be asked, it is loaded. An agent that an earlier version wrote does
    /// not count, so that it is written again.
    public var isInstalled: Bool {
        guard !env.isDemo, let agent = installedAgent, agent["Label"] as? String == AppInfo.scheduleLabel,
              let words = agent["ProgramArguments"] as? [String], let command = words.first,
              Array(words.dropFirst()) == [ScheduledScan.option],
              FileManager.default.isExecutableFile(atPath: command)
        else { return false }
        guard launchctl != nil else { return true }
        return isLoaded
    }

    /// True when there is a launch agent of Sauber's at all, whatever it says.
    public var hasAgent: Bool { !env.isDemo && FSScan.exists(plistURL) }

    /// Makes the launch agent match the settings: installed when the weekly scan is on,
    /// gone when it is off. Outside the app there is no program to schedule, so nothing is
    /// changed and the error says so.
    public func apply(_ settings: SauberSettings) throws {
        guard !env.isDemo else { return }
        // One change at a time: two switches flicked quickly, or the same setting changed in
        // two windows, must not write the file and call launchd across each other.
        try Self.oneAtATime.withLock { _ in try change(settings) }
        if settings.weeklyScan { askForNotifications() }
    }

    private static let oneAtATime = Mutex(())

    private func change(_ settings: SauberSettings) throws {
        guard let program else {
            if settings.weeklyScan || FSScan.exists(plistURL) { throw ScheduleError.notInAppBundle }
            return
        }
        if settings.weeklyScan {
            try install(settings, program: program)
        } else {
            try remove()
        }
    }

    // MARK: - Steps

    private var installedAgent: [String: Any]? {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return plist
    }

    private var isLoaded: Bool {
        run(["print", target])?.ok == true
    }

    private func install(_ settings: SauberSettings, program: URL) throws {
        guard FileManager.default.isExecutableFile(atPath: program.path) else {
            throw ScheduleError.commandMissing(program.path)
        }
        // An app opened straight from a download runs from a folder macOS makes up for the
        // occasion. A schedule that points there would stop working without a word.
        guard !program.pathComponents.contains("AppTranslocation") else { throw ScheduleError.appWillMove }
        let data: Data
        do {
            data = try plistData(settings, program: program)
        } catch {
            throw ScheduleError.cannotWrite(error.localizedDescription)
        }
        // Already as it should be: leave launchd alone.
        if (try? Data(contentsOf: plistURL)) == data, launchctl == nil || isLoaded { return }

        do {
            try FileManager.default.createDirectory(
                at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: plistURL, options: .atomic)
            // launchd refuses a job file that others can write.
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plistURL.path)
        } catch {
            throw ScheduleError.cannotWrite(error.localizedDescription)
        }

        guard launchctl != nil else { return }
        // Unload the old version, if any, then load the new one. launchd can take a moment
        // to let go of the old job, so loading is tried a few times.
        _ = run(["bootout", target])
        _ = run(["enable", target])
        var said = ""
        for attempt in 0..<4 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.4) }
            let result = run(["bootstrap", domain, plistURL.path])
            if result?.ok == true || isLoaded { return }
            said = result.map { Self.words($0) } ?? L("launchctl could not be started")
        }
        throw ScheduleError.launchctl(said)
    }

    private func remove() throws {
        if launchctl != nil, isLoaded {
            let result = run(["bootout", target])
            if result?.ok != true, isLoaded {
                throw ScheduleError.launchctl(result.map { Self.words($0) } ?? L("launchctl could not be started"))
            }
        }
        guard FSScan.exists(plistURL) else { return }

        // The file goes the way everything Sauber removes goes: through the clean engine
        // and its path checks. The engine is asynchronous and this is not, so wait for it.
        // The callers that wait for their turn may take up every thread Swift runs
        // asynchronous work on, which is why this piece brings a thread of its own.
        let env = self.env, url = plistURL
        let summary = Blocking.wait {
            await CleanEngine(env: env, journal: TrashJournal(file: nil), log: ActivityLog(directory: nil)).run([
                CleanRequest(
                    id: "schedule.launch-agent", section: .maintenance, title: L("Weekly scan schedule"),
                    paths: [url], method: .delete),
            ])
        }
        if FSScan.exists(url) {
            throw ScheduleError.cannotRemove(summary.outcomes.first?.failures.first ?? env.display(url))
        }
    }

    private func run(_ arguments: [String]) -> ProcessOutput? {
        guard let launchctl else { return nil }
        return try? ProcessRunner.runBlocking(launchctl, arguments, timeout: 20)
    }

    private static func words(_ output: ProcessOutput) -> String {
        let text = (output.errorText + output.text).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? L("launchctl ended with status \(String(output.status))") : text
    }
}

/// Waits, on the calling thread, for a piece of asynchronous work that runs elsewhere.
///
/// The work runs on a dispatch queue of its own and not on the threads Swift shares between
/// all asynchronous work: there are only as many of those as the Mac has cores, and if each
/// is taken by a caller that waits, work that needs one would never start.
private final class Blocking<Value: Sendable>: Sendable {
    private let value = Mutex<Value?>(nil)
    private let done = DispatchSemaphore(value: 0)

    static func wait(_ work: @escaping @Sendable () async -> Value) -> Value {
        let box = Blocking()
        Task.detached(executorPreference: OwnThread()) {
            let result = await work()
            box.value.withLock { $0 = result }
            box.done.signal()
        }
        box.done.wait()
        return box.value.withLock { $0 }!
    }
}

/// Runs asynchronous work on a dispatch queue made for it.
private final class OwnThread: TaskExecutor {
    private let queue = DispatchQueue(label: AppInfo.bundleID + ".schedule")

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
