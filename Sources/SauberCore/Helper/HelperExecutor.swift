import Foundation

/// The local Time Machine snapshots on the startup disk.
public struct LocalSnapshots: Sendable, Codable, Equatable {
    /// "com.apple.TimeMachine.2026-12-25-091500.local"
    public var names: [String]
    /// What thinning them can return. macOS does not say what each snapshot holds, so this
    /// is the space it reports as clearable on demand while snapshots exist.
    public var bytes: Int64
    /// False only for sample data, where the figure is exact.
    public var isEstimate: Bool

    public init(names: [String], bytes: Int64, isEstimate: Bool = true) {
        self.names = names
        self.bytes = bytes
        self.isEstimate = isEstimate
    }

    public var count: Int { names.count }

    /// The snapshot names in what `tmutil listlocalsnapshots /` prints. The same command
    /// also lists the snapshots macOS keeps for system updates; those are not Time
    /// Machine's and are left out.
    public static func parse(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("com.apple.TimeMachine.") }
    }

    /// What the helper's `.listLocalSnapshots` reply says.
    public init(reply: HelperReply) {
        self.init(names: reply.output.split(whereSeparator: \.isNewline).map(String.init), bytes: reply.bytes)
    }

    /// Free space on a volume and the part macOS can clear on demand.
    public static func volumeSpace(_ url: URL) -> (free: Int64, purgeable: Int64) {
        let fresh = URL(fileURLWithPath: url.path)
        guard let values = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityKey]) else { return (0, 0) }
        let free = Int64(values.volumeAvailableCapacity ?? 0)
        let withPurgeable = ClearableSpace.shared.bytes(on: url) ?? 0
        return (free, max(withPurgeable - free, 0))
    }
}

/// Does the helper's tasks. Every program is named by its full path and given a fixed list
/// of arguments; there is no shell, and nothing from the app is ever run. The few values
/// that do come from the app (a label, a user, a path) pass `HelperValidator` first.
public struct HelperExecutor: Sendable {
    /// "/" in the helper. In tests, a folder that stands in for it: tools and folders are
    /// looked up below it.
    public var root: URL
    public var now: @Sendable () -> Date
    public var validator: HelperValidator
    /// Free space on the startup disk and the part macOS can clear on demand.
    public var volumeSpace: @Sendable () -> (free: Int64, purgeable: Int64)
    /// Who must own a launch daemon's property list before it is handed to launchd: root.
    /// Tests, which cannot make files of root's, name themselves.
    public var daemonOwner: UInt32

    public init(
        root: URL = URL(fileURLWithPath: "/"),
        now: @escaping @Sendable () -> Date = { Date() },
        userExists: @escaping @Sendable (UInt32) -> Bool = { getpwuid($0) != nil },
        isAdministrator: @escaping @Sendable (UInt32) -> Bool = { AdministratorGroup.contains($0) },
        volumeSpace: (@Sendable () -> (free: Int64, purgeable: Int64))? = nil,
        daemonOwner: UInt32 = 0,
        account: (@Sendable (UInt32) -> (home: String, group: UInt32)?)? = nil
    ) {
        self.daemonOwner = daemonOwner
        self.root = root
        self.now = now
        var validator = HelperValidator(root: root, userExists: userExists, isAdministrator: isAdministrator)
        if let account { validator.account = account }
        self.validator = validator
        self.volumeSpace = volumeSpace ?? { LocalSnapshots.volumeSpace(root) }
    }

    /// The programs the helper may start. Nothing else is ever started.
    enum Tool: String {
        case tmutil = "/usr/bin/tmutil"
        case dscacheutil = "/usr/bin/dscacheutil"
        case killall = "/usr/bin/killall"
        case mdutil = "/usr/bin/mdutil"
        case diskutil = "/usr/sbin/diskutil"
        case sfltool = "/usr/bin/sfltool"
        case launchctl = "/bin/launchctl"
    }

    /// The space `tmutil thinlocalsnapshots` is asked to return: more than any disk holds,
    /// so every snapshot that can go does.
    public static let thinPurgeAmount = "999999999999999"

    /// Answers one request from the app. `version` is the helper's own. Every account may ask
    /// for the version; the tasks are for administrators.
    public func answer(_ request: HelperRequest, callerUID: UInt32?, version: String) -> HelperReply {
        switch request {
        case .version: HelperReply(ok: true, output: version)
        case .task(let task): execute(task, callerUID: callerUID)
        }
    }

    /// Checks who asks and what for, and does it.
    public func execute(_ task: HelperTask, callerUID: UInt32?) -> HelperReply {
        do {
            try validator.check(task, callerUID: callerUID)
        } catch {
            return HelperReply(ok: false, output: "Refused: \(error)")
        }

        switch task {
        case .thinLocalSnapshots:
            let before = volumeSpace().free
            let result = run(.tmutil, ["thinlocalsnapshots", "/", Self.thinPurgeAmount, "4"], timeout: task.timeout)
            let after = volumeSpace().free
            return HelperReply(ok: result.ok, output: result.text, bytes: result.ok ? max(after - before, 0) : 0)

        case .listLocalSnapshots:
            let result = run(.tmutil, ["listlocalsnapshots", "/"], timeout: task.timeout)
            guard result.ok else { return HelperReply(ok: false, output: result.text) }
            let names = LocalSnapshots.parse(result.text)
            return HelperReply(
                ok: true, output: names.joined(separator: "\n"), bytes: names.isEmpty ? 0 : volumeSpace().purgeable)

        case .flushDNSCache:
            // Half the time each, so the answer comes before the app stops waiting.
            let cache = run(.dscacheutil, ["-flushcache"], timeout: task.timeout / 2)
            let responder = run(.killall, ["-HUP", "mDNSResponder"], timeout: task.timeout / 2)
            var lines: [String] = []
            if !cache.ok { lines.append("dscacheutil -flushcache: \(cache.text)") }
            if !responder.ok { lines.append("killall -HUP mDNSResponder: \(responder.text)") }
            return HelperReply(ok: cache.ok && responder.ok, output: lines.joined(separator: "\n"))

        case .reindexSpotlight:
            return reply(run(.mdutil, ["-E", "/"], timeout: task.timeout))

        case .verifyStartupDisk:
            return reply(run(.diskutil, ["verifyVolume", "/"], timeout: task.timeout))

        case .resetHomePermissions(let uid):
            return reply(run(.diskutil, ["resetUserPermissions", "/", String(uid)], timeout: task.timeout))

        case .dumpBackgroundItems:
            // Whoever asked reads this as a file: what the tool printed, to the letter, and
            // nothing it said on the side.
            let result = run(.sfltool, ["dumpbtm"], timeout: task.timeout)
            return HelperReply(ok: result.ok, output: result.ok ? result.printed : result.text)

        case .setSystemDaemon(let label, let enabled):
            return setDaemon(label, enabled: enabled)

        case .measureSystemJunk:
            let found = HelperJunkPlan(root: root, now: now()).measure()
            return HelperReply(ok: true, output: found.lines, bytes: found.bytes)

        case .cleanSystemJunk:
            let done = HelperJunkPlan(root: root, now: now()).clean()
            let output = done.failures.isEmpty ? done.lines : (done.lines + "\nLeft in place:\n" + done.failures.joined(separator: "\n"))
            // macOS keeps a few cache folders to itself, even from root, so something nearly
            // always stays behind. That is no failure when the rest went; the reply names it.
            return HelperReply(ok: done.failures.isEmpty || done.bytes > 0, output: output, bytes: done.bytes)

        case .removeSystemLeftover(let path):
            do {
                // Checked again here, at the moment of removal, and removed through the
                // folder that the check opened.
                let place = try HelperValidator.checkLeftoverPath(path)
                let folder = try validator.openLeftover(place)
                let tally = folder.remove(place.name)
                return HelperReply(
                    ok: tally.failures.isEmpty, output: tally.failures.joined(separator: "\n"), bytes: tally.bytes)
            } catch {
                return HelperReply(ok: false, output: "Refused: \(error)")
            }

        case .trashApplication(let path, let uid):
            do {
                return try trashApplication(path, for: uid)
            } catch {
                return HelperReply(ok: false, output: "Refused: \(error)")
            }
        }
    }

    // MARK: - Apps of the administrator

    /// Moves an app to the Trash of the user who asked. Everything is checked again here, at
    /// the moment of the move, and done through the folders the checks opened.
    ///
    /// The app is first moved into a folder beside it that only the helper can enter. There
    /// it is handed to the user, where nobody can swap a part of it for a link while that
    /// happens. Only then does it go to the Trash. If a step fails, the app goes back to
    /// where it was.
    private func trashApplication(_ path: String, for uid: UInt32) throws -> HelperReply {
        let place = try HelperValidator.checkApplicationPath(path)
        let folder = try validator.openApplication(place)
        let trash = try validator.openTrash(of: uid)
        // A move between two disks is a copy, which the helper does not make.
        guard trash.folder.volume == folder.volume else { throw HelperRejection.otherVolume(path) }

        let holding = ".sauber-moving-\(UUID().uuidString)"
        guard let staging = folder.makePrivateFolder(holding) else {
            return HelperReply(ok: false, output: "\(place.folder) could not be written to")
        }
        func giveUp(_ why: String, back: Bool) -> HelperReply {
            if back { _ = staging.move(place.name, to: folder, as: place.name) }
            folder.removeEmptyFolder(holding)
            return HelperReply(ok: false, output: why)
        }
        if let error = folder.move(place.name, to: staging, as: place.name) {
            return giveUp("\(path): \(String(cString: strerror(error)))", back: false)
        }
        let size = staging.measure(place.name)
        let handed = staging.hand(place.name, to: uid, group: trash.group)
        guard handed.failures.isEmpty else {
            return giveUp(handed.failures.prefix(3).joined(separator: "\n"), back: true)
        }
        // The name it had, or the name with a number when the Trash has one like it.
        let base = String(place.name.dropLast(4))
        for attempt in 0 ..< 200 {
            let name = attempt == 0 ? place.name : "\(base) \(attempt + 1).app"
            switch staging.move(place.name, to: trash.folder, as: name) {
            case nil:
                folder.removeEmptyFolder(holding)
                return HelperReply(ok: true, output: trash.path + "/" + name, bytes: size.bytes)
            case EEXIST?, ENOTEMPTY?:
                continue
            case let error?:
                return giveUp("\(trash.path): \(String(cString: strerror(error)))", back: true)
            }
        }
        return giveUp("The Trash already has too many apps of that name", back: true)
    }

    // MARK: - Launch daemons

    /// `launchctl` answers at once; anything slower is stuck.
    private static let launchctlTimeout: TimeInterval = 15

    /// Turns a daemon on or off for good and right now. `enable` and `disable` only change
    /// what launchd does at the next start of the Mac, so the job is also unloaded or loaded.
    /// The setting is what was asked for: if only the second half does not work, the reply is
    /// still ok and its text says that a restart finishes it.
    private func setDaemon(_ label: String, enabled: Bool) -> HelperReply {
        let target = "system/\(label)"
        let setting = launchctl([enabled ? "enable" : "disable", target])
        guard setting.ok else { return reply(setting) }

        if enabled {
            if isLoaded(target) { return HelperReply(ok: true) }
            guard let file = daemonFile(for: label) else {
                return HelperReply(ok: true, output: "\(label) is on and starts when the Mac restarts")
            }
            let start = launchctl(["bootstrap", "system", file])
            if start.ok || isLoaded(target) { return HelperReply(ok: true) }
            return HelperReply(ok: true, output: "\(label) is on and starts when the Mac restarts: \(start.text)")
        }

        if !isLoaded(target) { return HelperReply(ok: true) }
        let stop = launchctl(["bootout", target])
        if stop.ok { return HelperReply(ok: true) }
        // A daemon that takes its time to quit is reported as "in progress".
        for _ in 0..<10 {
            if !isLoaded(target) { return HelperReply(ok: true) }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return HelperReply(ok: true, output: "\(label) is off and stops when the Mac restarts: \(stop.text)")
    }

    private func launchctl(_ arguments: [String]) -> ToolResult {
        run(.launchctl, arguments, timeout: Self.launchctlTimeout)
    }

    private func isLoaded(_ target: String) -> Bool {
        launchctl(["print", target]).ok
    }

    /// The property list in /Library/LaunchDaemons that is `label`'s, by what it says inside
    /// and not by its name. Only the owner may be able to write the folder and the file, or
    /// someone else would decide what root starts, and could swap it after this look.
    private func daemonFile(for label: String) -> String? {
        let place = "/Library/LaunchDaemons"
        guard let folder = SecureFolder.open(place, below: root), folder.isWritable(onlyBy: daemonOwner) else { return nil }
        for name in folder.names() where name.hasSuffix(".plist") {
            guard let st = folder.status(of: name), SecureFolder.isWritable(st, onlyBy: daemonOwner),
                  let data = folder.contents(of: name, limit: HelperValidator.largestPropertyList),
                  HelperValidator.label(in: data) == label
            else { continue }
            let path = place + "/" + name
            return root.path == "/" ? path : root.path + path
        }
        return nil
    }

    // MARK: - Running a tool

    private struct ToolResult {
        var ok: Bool
        /// What it printed and what it complained about, trimmed: for a person to read.
        var text: String
        /// Exactly what it printed.
        var printed = ""
    }

    private func reply(_ result: ToolResult) -> HelperReply {
        HelperReply(ok: result.ok, output: result.text)
    }

    /// Runs one of the fixed tools and returns what it printed. A tool that cannot start,
    /// fails or takes too long is a failure, with the reason as its text.
    private func run(_ tool: Tool, _ arguments: [String], timeout: TimeInterval) -> ToolResult {
        let path = String(tool.rawValue.dropFirst())
        let executable = root.path == "/" ? URL(fileURLWithPath: tool.rawValue) : root.appendingPathComponent(path)
        do {
            let output = try ProcessRunner.runBlocking(
                executable, arguments,
                environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"],
                currentDirectory: URL(fileURLWithPath: "/"), timeout: timeout)
            let said = [output.trimmed, output.errorText.trimmingCharacters(in: .whitespacesAndNewlines)]
                .filter { !$0.isEmpty }.joined(separator: "\n")
            if output.ok { return ToolResult(ok: true, text: said, printed: output.text) }
            return ToolResult(ok: false, text: said.isEmpty ? "ended with status \(output.status)" : said)
        } catch {
            return ToolResult(ok: false, text: "\(error)")
        }
    }
}
