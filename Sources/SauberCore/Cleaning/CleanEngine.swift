import Foundation
import Synchronization

/// How something is removed.
public enum CleanMethod: Sendable, Hashable, Codable {
    /// Remove the file or folder itself.
    case delete
    /// Empty the folder and keep it.
    case deleteContents
    /// Move to the Trash, noted so it can be put back.
    case trash
    /// Let the tool that owns the data clean it: `go clean -cache`, `xcrun simctl delete …`.
    case command(tool: String, arguments: [String])

    public var isCommand: Bool {
        if case .command = self { return true }
        return false
    }

    /// The command as the user would type it, or nil for the file methods.
    public var commandLine: String? {
        guard case .command(let tool, let arguments) = self else { return nil }
        return ([tool] + arguments).joined(separator: " ")
    }
}

/// One thing to remove.
public struct CleanRequest: Sendable, Identifiable {
    public var id: String
    public var section: SectionID
    public var title: String
    /// What is removed, or for a command, what is measured before and after.
    public var paths: [URL]
    public var method: CleanMethod
    /// Apps that must be closed first, by bundle ID.
    public var requiresClosedApps: [String]
    /// For `.deleteContents`: remove only the children with these names. What was added to
    /// the folder since they were listed stays.
    public var onlyChildren: Set<String>?
    /// The request names a virtual machine or a disk of one, found and checked as such.
    /// Without this `PathSafety` refuses those kinds of file.
    public var removesMachineFiles: Bool
    /// The request is an app the user chose to uninstall. If it belongs to the administrator,
    /// so that this account cannot move it, the helper tool is asked to. Nothing else is
    /// ever handed to the helper this way.
    public var isApplication: Bool

    public init(
        id: String, section: SectionID, title: String, paths: [URL], method: CleanMethod,
        requiresClosedApps: [String] = [], onlyChildren: Set<String>? = nil, removesMachineFiles: Bool = false,
        isApplication: Bool = false
    ) {
        self.isApplication = isApplication
        self.id = id
        self.section = section
        self.title = title
        self.paths = paths
        self.method = method
        self.requiresClosedApps = requiresClosedApps
        self.onlyChildren = onlyChildren
        self.removesMachineFiles = removesMachineFiles
    }
}

/// What happened to one request.
public struct CleanOutcome: Sendable, Identifiable, Codable {
    public var id: String
    public var section: SectionID
    public var title: String
    public var freedBytes: Int64
    public var removedItems: Int
    /// Why nothing was done, if nothing was: "Xcode is open".
    public var skipped: String?
    /// Paths that could not be removed, with the reason.
    public var failures: [String]

    public init(
        id: String, section: SectionID, title: String, freedBytes: Int64 = 0, removedItems: Int = 0,
        skipped: String? = nil, failures: [String] = []
    ) {
        self.id = id
        self.section = section
        self.title = title
        self.freedBytes = freedBytes
        self.removedItems = removedItems
        self.skipped = skipped
        self.failures = failures
    }
}

public struct CleanSummary: Sendable, Codable {
    public var freedBytes: Int64
    public var removedItems: Int
    public var outcomes: [CleanOutcome]
    public var seconds: Double
    /// Nothing was changed: these are the figures a real run would have.
    public var dryRun: Bool

    public init(freedBytes: Int64 = 0, removedItems: Int = 0, outcomes: [CleanOutcome] = [], seconds: Double = 0, dryRun: Bool = false) {
        self.freedBytes = freedBytes
        self.removedItems = removedItems
        self.outcomes = outcomes
        self.seconds = seconds
        self.dryRun = dryRun
    }

    public static let nothing = CleanSummary()

    public func freed(in section: SectionID) -> Int64 {
        outcomes.filter { $0.section == section }.reduce(0) { $0 + $1.freedBytes }
    }

    public func items(in section: SectionID) -> Int {
        outcomes.filter { $0.section == section }.reduce(0) { $0 + $1.removedItems }
    }

    public mutating func merge(_ other: CleanSummary) {
        freedBytes += other.freedBytes
        removedItems += other.removedItems
        outcomes += other.outcomes
        seconds += other.seconds
    }
}

/// Stop, as the person asks for it: the engine finishes the folder or the command in hand and
/// begins nothing more. Unlike ending the task, it never cuts a running tool short, so a
/// worktree or a container is not left half removed.
public final class CleanStop: Sendable {
    private let asked = Mutex(false)

    public init() {}

    public func stop() { asked.withLock { $0 = true } }

    public var isAsked: Bool { asked.withLock { $0 } }
}

public struct CleanProgress: Sendable {
    public var done: Int
    public var total: Int
    public var title: String
    public var freedBytes: Int64
    /// The folder, file or command in hand, as it is shown. Nil between two of them.
    public var path: String?

    public init(done: Int, total: Int, title: String, freedBytes: Int64, path: String? = nil) {
        self.done = done
        self.total = total
        self.title = title
        self.freedBytes = freedBytes
        self.path = path
    }
}

/// Removes things. Every path is checked by `PathSafety` first, apps that must be closed
/// are checked, and what was removed is written to the log.
public struct CleanEngine: Sendable {
    public let env: SystemEnvironment
    public let journal: TrashJournal
    public let log: ActivityLog
    /// Moves one thing to the Trash and says where it ended up. Tests put a stand-in here
    /// so nothing lands in the real Trash.
    public let moveToTrash: @Sendable (URL) throws -> URL
    /// Moves an app that belongs to the administrator to the Trash, through the helper tool.
    /// Returns where it is in the Trash. Nil where there is no helper.
    public let trashApplication: (@Sendable (URL) async throws -> URL)?
    /// Whether caches are deleted or moved to the Trash, as set in Settings.
    public let cacheRemoval: @Sendable () -> SauberSettings.CacheRemoval
    /// Paths the user excluded in Settings. Nothing at, below or around one is removed.
    public let exclusions: @Sendable () -> [String]

    /// The only tools a clean may start. Commands come from Sauber's own rules, never from
    /// anything read off the disk.
    public static let allowedTools: Set<String> = [
        "xcrun", "go", "uv", "pnpm", "npm", "yarn", "bun", "pod", "brew", "docker", "colima", "cargo",
        "gradle", "pip3", "flutter", "dart", "dotnet", "qlmanage", "git", "lume", "limactl", "tart",
    ]

    /// The tools that keep virtual machines may be given one command each, to delete one
    /// machine by its name: `lume delete <name> --storage <place> --force`,
    /// `limactl delete <name>`, `tart delete <name>`. A name that could be read as an option
    /// or a path is refused.
    static func isAllowedMachineCommand(_ tool: String, _ arguments: [String]) -> Bool {
        switch tool {
        case "lume":
            arguments.count == 5 && arguments[0] == "delete" && isPlainName(arguments[1])
                && arguments[2] == "--storage" && isPlainName(arguments[3]) && arguments[4] == "--force"
        case "limactl", "tart":
            arguments.count == 2 && arguments[0] == "delete" && isPlainName(arguments[1])
        default:
            false
        }
    }

    static let machineTools: Set<String> = ["lume", "limactl", "tart"]

    /// A name that is safe as one argument of a command: it starts with a letter or a digit
    /// and has only letters, digits, ".", "_" and "-" in it, so it is no option and no path.
    public static func isPlainName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, CharacterSet.alphanumerics.contains(first), name.count <= 128 else {
            return false
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return name.unicodeScalars.allSatisfy(allowed.contains) && !name.contains("..")
    }

    /// git can do anything to a repository, so a clean may give it one command only:
    /// `git -c status.showUntrackedFiles=all -C <repository> worktree remove <folder>`, without
    /// `--force`, for the folder the request names. git itself then refuses a worktree with
    /// unsaved work; the setting makes it count files in no commit even where the user's own
    /// settings hide them.
    static func isAllowedGit(_ arguments: [String], paths: [URL]) -> Bool {
        arguments.count == 7 && arguments[0] == "-c" && arguments[1] == "status.showUntrackedFiles=all"
            && arguments[2] == "-C" && arguments[4] == "worktree" && arguments[5] == "remove"
            && paths.count == 1 && paths[0].path == arguments[6] && !arguments[3].hasPrefix("-") && arguments[6].hasPrefix("/")
    }

    public init(
        env: SystemEnvironment, journal: TrashJournal, log: ActivityLog,
        moveToTrash: (@Sendable (URL) throws -> URL)? = nil,
        trashApplication: (@Sendable (URL) async throws -> URL)? = nil,
        cacheRemoval: @escaping @Sendable () -> SauberSettings.CacheRemoval = { .delete },
        exclusions: @escaping @Sendable () -> [String] = { [] }
    ) {
        self.env = env
        self.journal = journal
        self.log = log
        self.moveToTrash = moveToTrash ?? Self.systemTrash
        self.trashApplication = trashApplication
        self.cacheRemoval = cacheRemoval
        self.exclusions = exclusions
    }

    /// The real Trash, through Finder's own mechanism.
    public static let systemTrash: @Sendable (URL) throws -> URL = { url in
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return (resulting as URL?) ?? url
    }

    /// A Trash inside a stand-in home folder, for tests.
    public static func fixtureTrash(home: URL) -> @Sendable (URL) throws -> URL {
        { url in
            let trash = home.appendingPathComponent(".Trash")
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            var target = trash.appendingPathComponent(url.lastPathComponent)
            var n = 1
            while FSScan.exists(target) {
                n += 1
                target = trash.appendingPathComponent("\(url.lastPathComponent) \(n)")
            }
            try FileManager.default.moveItem(at: url, to: target)
            return target
        }
    }

    /// Runs the requests in order. With `dryRun` nothing is changed and the summary says what
    /// would be freed. `logTask` marks the log entry for code that looks for it later.
    public func run(
        _ requests: [CleanRequest],
        dryRun: Bool = false,
        logTitle: String = L("Clean"),
        logTask: String? = nil,
        stop: CleanStop? = nil,
        progress: (@Sendable (CleanProgress) -> Void)? = nil
    ) async -> CleanSummary {
        let start = Date()
        var summary = CleanSummary(dryRun: dryRun)
        var details: [ActivityDetail] = []
        guard !env.isDemo else { return summary }

        for (i, request) in requests.enumerated() {
            if Task.isCancelled || stop?.isAsked == true { break }
            progress?(CleanProgress(done: i, total: requests.count, title: request.title, freedBytes: summary.freedBytes))
            // Within one request: what is in hand now, and what it has freed so far.
            let freedBefore = summary.freedBytes
            let total = requests.count
            let outcome = await run(request, dryRun: dryRun, details: &details, stop: stop) { path, freed in
                progress?(CleanProgress(done: i, total: total, title: request.title, freedBytes: freedBefore + freed, path: path))
            }
            summary.freedBytes += outcome.freedBytes
            summary.removedItems += outcome.removedItems
            summary.outcomes.append(outcome)
        }
        summary.seconds = Date().timeIntervalSince(start)
        progress?(CleanProgress(done: requests.count, total: requests.count, title: "", freedBytes: summary.freedBytes))

        if !dryRun, !requests.isEmpty {
            await log.record(ActivityEntry(
                kind: .clean, title: logTitle,
                result: L("\(ByteFormat.string(summary.freedBytes)) cleared, \(summary.removedItems) items"),
                bytes: summary.freedBytes, items: summary.removedItems, details: details, task: logTask))
        }
        return summary
    }

    private func run(
        _ request: CleanRequest, dryRun: Bool, details: inout [ActivityDetail], stop: CleanStop? = nil,
        note: (_ path: String, _ freedSoFar: Int64) -> Void = { _, _ in }
    ) async -> CleanOutcome {
        var outcome = CleanOutcome(
            id: request.id, section: request.section, title: request.title,
            freedBytes: 0, removedItems: 0, skipped: nil, failures: [])

        let open = request.requiresClosedApps.filter { env.isRunning($0) }
        if let first = open.first {
            outcome.skipped = L("\(appName(first)) is open")
            return outcome
        }

        let safety = PathSafety(env: env)
        switch request.method {
        case .command(let tool, let arguments):
            guard Self.allowedTools.contains(tool), let exe = env.tool(tool) else {
                outcome.skipped = L("\(tool) is not installed")
                return outcome
            }
            if tool == "git", !Self.isAllowedGit(arguments, paths: request.paths) {
                outcome.skipped = L("Sauber does not run that git command")
                return outcome
            }
            if Self.machineTools.contains(tool), !Self.isAllowedMachineCommand(tool, arguments) {
                outcome.skipped = L("Sauber does not run that \(tool) command")
                return outcome
            }
            // The tool knows nothing about exclusions, so it may not run on a folder with one.
            if request.paths.contains(where: { SettingsPaths.touchesExclusion($0, exclusions: exclusions(), env: env) }) {
                outcome.skipped = L("Settings excludes something in it")
                return outcome
            }
            var before = FSMeasure.zero
            for path in request.paths {
                let survey = FSScan.survey(path, volume: env.volume)
                // Nor does it stop at a disk that is mounted in its folder.
                if (try? safety.checkVolume(path)) == nil || !survey.mounts.isEmpty {
                    outcome.skipped = L("Another disk is mounted in it")
                    return outcome
                }
                before.add(survey.size)
            }
            // Stopped while measuring: the sizes are not complete and nothing was started.
            if Task.isCancelled {
                outcome.skipped = L("Stopped")
                return outcome
            }
            if dryRun {
                outcome.freedBytes = before.bytes
                outcome.removedItems = max(before.files, 1)
                return outcome
            }
            note(request.paths.first.map { env.display($0) } ?? ([tool] + arguments).joined(separator: " "), 0)
            do {
                let result = try await ProcessRunner.run(
                    exe, arguments, currentDirectory: URL(fileURLWithPath: "/"), timeout: 900)
                if !result.ok {
                    outcome.failures.append(L("\(tool) ended with status \(String(result.status)): \(String(result.errorText.prefix(300)))"))
                }
            } catch {
                outcome.failures.append("\(error)")
            }
            // In a task of its own, so that a stop does not cut the measuring short: what is
            // missing from it would count as removed.
            let paths = request.paths
            let after = await Task.detached {
                paths.reduce(FSMeasure.zero) { var m = $0; m.add(FSScan.measure($1)); return m }
            }.value
            outcome.freedBytes = max(before.bytes - after.bytes, 0)
            outcome.removedItems = max(before.files - after.files, outcome.failures.isEmpty ? 1 : 0)
            details.append(ActivityDetail(path: ([tool] + arguments).joined(separator: " "), bytes: outcome.freedBytes))

        case .delete, .deleteContents, .trash:
            for url in request.paths {
                if Task.isCancelled || stop?.isAsked == true { break }
                do {
                    try safety.check(url, method: request.method, machineFiles: request.removesMachineFiles)
                } catch {
                    outcome.failures.append("\(error)")
                    continue
                }
                guard FSScan.exists(url) else { continue }
                let targets = request.method == .deleteContents
                    ? FSScan.children(url).filter { request.onlyChildren?.contains($0.lastPathComponent) ?? true }
                    : [url]
                // Emptying the Trash is the one case that cannot itself go to the Trash.
                let isTrash = url.standardizedFileURL.path == env.home.appendingPathComponent(".Trash").path
                let toTrash = request.method == .trash || (!isTrash && cacheRemoval() == .trash)
                for target in targets {
                    if Task.isCancelled || stop?.isAsked == true { break }
                    if request.method == .deleteContents {
                        do {
                            // What is in the Trash may be of any kind, but not another disk.
                            if isTrash {
                                try safety.checkVolume(target)
                            } else {
                                try safety.check(target, method: .delete)
                            }
                        } catch {
                            outcome.failures.append("\(error)")
                            continue
                        }
                    }
                    if !isTrash, SettingsPaths.touchesExclusion(target, exclusions: exclusions(), env: env) {
                        outcome.failures.append(L("\(env.display(target)): left alone, Settings excludes it or something in it"))
                        continue
                    }
                    let survey = FSScan.survey(target, volume: env.volume)
                    // Stopped while measuring: the size is not complete, and nothing more is
                    // to be removed.
                    if Task.isCancelled { break }
                    let size = survey.size
                    let shown = env.display(target)
                    if let mount = survey.mounts.first {
                        let place = env.display(URL(fileURLWithPath: mount))
                        outcome.failures.append(L("\(shown): left alone, another disk is mounted in it at \(place)"))
                        continue
                    }
                    if dryRun {
                        outcome.freedBytes += size.bytes
                        outcome.removedItems += max(size.files, 1)
                        continue
                    }
                    note(shown, outcome.freedBytes)
                    do {
                        if toTrash {
                            let trashed: URL
                            do {
                                trashed = try moveToTrash(target)
                            } catch {
                                // An app that belongs to the administrator: this account may
                                // not move it, the helper tool may.
                                guard request.isApplication, let trashApplication, access(target.path, W_OK) != 0 else { throw error }
                                trashed = try await trashApplication(target)
                            }
                            await journal.record(original: target, trashed: trashed, bytes: size.bytes)
                        } else {
                            try FileManager.default.removeItem(at: target)
                        }
                        outcome.freedBytes += size.bytes
                        outcome.removedItems += max(size.files, 1)
                        details.append(ActivityDetail(path: shown, bytes: size.bytes))
                    } catch let error as HelperError {
                        outcome.failures.append("\(shown): \(error.description)")
                    } catch {
                        outcome.failures.append("\(shown): \(error.localizedDescription)")
                    }
                }
            }
        }
        return outcome
    }

    private func appName(_ bundleID: String) -> String {
        let known = [
            "com.apple.dt.Xcode": "Xcode", "com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome",
            "org.mozilla.firefox": "Firefox", "com.microsoft.edgemac": "Microsoft Edge", "company.thebrowser.Browser": "Arc",
            "com.google.android.studio": "Android Studio", "com.apple.iphonesimulator": "Simulator",
            "com.docker.docker": "Docker", "com.brave.Browser": "Brave",
            "org.mozilla.firefoxdeveloperedition": "Firefox Developer Edition", "org.mozilla.nightly": "Firefox Nightly",
            "com.vivaldi.Vivaldi": "Vivaldi", "com.operasoftware.Opera": "Opera", "org.chromium.Chromium": "Chromium",
            "com.utmapp.UTM": "UTM", "com.parallels.desktop.console": "Parallels Desktop", "com.vmware.fusion": "VMware Fusion",
            "org.virtualbox.app.VirtualBox": "VirtualBox", "codes.rambo.VirtualBuddy": "VirtualBuddy",
        ]
        return known[bundleID] ?? bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }
}
