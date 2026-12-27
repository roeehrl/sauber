import Foundation

/// How a task ended.
public struct MaintenanceOutcome: Sendable, Equatable {
    public var ok: Bool
    /// "No errors", "21.5 GB returned", "Failed: …". What the log and the row say.
    public var result: String
    /// Space the task returned, where it has a figure.
    public var bytes: Int64
    /// False when the task never started (no helper), so there is nothing to log.
    public var started: Bool

    public init(ok: Bool, result: String, bytes: Int64 = 0, started: Bool = true) {
        self.ok = ok
        self.result = result
        self.bytes = bytes
        self.started = started
    }
}

/// Runs one maintenance task and writes down how it went. Five tasks go to the root
/// helper; resetting Quick Look needs no root and goes through the clean engine, which
/// runs `qlmanage` for it.
public struct MaintenanceRunner: Sendable {
    public let context: AppContext
    /// The user whose home folder "Reset home folder permissions" is about.
    public var userID: UInt32

    public init(context: AppContext, userID: UInt32 = getuid()) {
        self.context = context
        self.userID = userID
    }

    /// Runs the task. In the demo nothing is run: the answer is what a good run would say.
    public func run(_ id: MaintenanceTaskID) async -> MaintenanceOutcome {
        if context.isDemo { return Self.sample(id) }

        let outcome: MaintenanceOutcome
        if let task = id.helperTask(userID: userID) {
            do {
                outcome = Self.interpret(id, try await context.helper.run(task), units: context.settings.value.units)
            } catch HelperError.unavailable(let why) {
                // Nothing ran. Say why and leave the log alone.
                return MaintenanceOutcome(ok: false, result: why, started: false)
            } catch {
                outcome = MaintenanceOutcome(ok: false, result: MaintenanceText.failed(Self.firstLine("\(error)")))
            }
        } else {
            outcome = await resetQuickLook()
            if !outcome.started { return outcome }
        }

        let now = context.env.now()
        await context.log.record(ActivityEntry(
            date: now, kind: .maintenance, title: id.title, result: outcome.result,
            bytes: outcome.bytes > 0 ? outcome.bytes : nil,
            details: id.commands(userID: userID).map { ActivityDetail(path: $0, bytes: 0) },
            task: id.rawValue, ok: outcome.ok))
        var history = MaintenanceHistory.load(context)
        history[id] = MaintenanceRun(date: now, result: outcome.result, ok: outcome.ok)
        history.save(context)
        return outcome
    }

    // MARK: - Quick Look

    /// The two commands that reset Quick Look, as requests for the clean engine. The first
    /// one names the thumbnail cache so the engine can say how much went.
    public static func quickLookRequests(_ env: SystemEnvironment) -> [CleanRequest] {
        [
            CleanRequest(
                id: "maintenance.quicklook.cache", section: .maintenance, title: L("Quick Look thumbnail cache"),
                paths: quickLookCacheFolders(env), method: .command(tool: "qlmanage", arguments: ["-r", "cache"])),
            CleanRequest(
                id: "maintenance.quicklook.generators", section: .maintenance, title: L("Quick Look generators"),
                paths: [], method: .command(tool: "qlmanage", arguments: ["-r"])),
        ]
    }

    /// Where Quick Look keeps its thumbnails: in the user's cache folder under /var/folders.
    /// Only measured, never removed by Sauber itself.
    public static func quickLookCacheFolders(_ env: SystemEnvironment) -> [URL] {
        let base: URL
        if env.isRealRoot {
            var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
            guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count) > 0 else { return [] }
            let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            base = URL(fileURLWithPath: String(decoding: bytes, as: UTF8.self))
        } else {
            base = env.expand("/private/var/folders/sauber/C")
        }
        return [base.appendingPathComponent("com.apple.quicklook.ThumbnailsAgent/com.apple.QuickLook.thumbnailcache")]
    }

    private func resetQuickLook() async -> MaintenanceOutcome {
        let summary = await context.engine.run(
            Self.quickLookRequests(context.env), logTitle: MaintenanceReport.quickLookEngineTitle,
            logTask: MaintenanceReport.quickLookEngineTask)
        if let skipped = summary.outcomes.compactMap(\.skipped).first {
            return MaintenanceOutcome(ok: false, result: L("Not run: \(skipped)"), started: false)
        }
        if let failure = summary.outcomes.flatMap(\.failures).first {
            return MaintenanceOutcome(ok: false, result: MaintenanceText.failed(Self.firstLine(failure)), bytes: summary.freedBytes)
        }
        return MaintenanceOutcome(ok: true, result: L("Reset"), bytes: summary.freedBytes)
    }

    // MARK: - Words

    /// Turns the helper's reply into the few words the log and the row show.
    public static func interpret(_ id: MaintenanceTaskID, _ reply: HelperReply, units: ByteUnits = .decimal) -> MaintenanceOutcome {
        guard reply.ok else {
            let why = firstLine(reply.output)
            if id == .verifyDisk {
                // diskutil's first line is only a heading. Its verdict is the "Error: " line
                // ("Error: -69845: File system verify or repair failed"), and an "Underlying
                // error" with no news in it may follow that.
                let lines = reply.output.split(whereSeparator: \.isNewline).map(String.init)
                let error = lines.last { $0.hasPrefix("Error: ") }.map { String($0.dropFirst("Error: ".count)) }
                let verdict = clip(error ?? lines.last ?? "")
                return MaintenanceOutcome(ok: false, result: MaintenanceText.failed(verdict))
            }
            return MaintenanceOutcome(ok: false, result: MaintenanceText.failed(why))
        }
        switch id {
        case .thinSnapshots:
            return reply.bytes > 0
                ? MaintenanceOutcome(ok: true, result: L("\(ByteFormat.string(reply.bytes, units: units)) returned"), bytes: reply.bytes)
                : MaintenanceOutcome(ok: true, result: L("Nothing to return"))
        case .flushDNS: return MaintenanceOutcome(ok: true, result: L("Flushed"))
        case .reindexSpotlight: return MaintenanceOutcome(ok: true, result: L("Rebuilding started"))
        case .resetPermissions: return MaintenanceOutcome(ok: true, result: L("Reset"))
        case .verifyDisk: return MaintenanceOutcome(ok: true, result: L("No errors"))
        case .resetQuickLook: return MaintenanceOutcome(ok: true, result: L("Reset"))
        }
    }

    /// What a good run says, for the demo.
    public static func sample(_ id: MaintenanceTaskID) -> MaintenanceOutcome {
        switch id {
        case .thinSnapshots: MaintenanceOutcome(ok: true, result: L("6.2 GB returned"), bytes: 6_200_000_000)
        case .flushDNS: MaintenanceOutcome(ok: true, result: L("Flushed"))
        case .reindexSpotlight: MaintenanceOutcome(ok: true, result: L("Rebuilding started"))
        case .resetPermissions: MaintenanceOutcome(ok: true, result: L("Reset"))
        case .verifyDisk: MaintenanceOutcome(ok: true, result: L("No errors"))
        case .resetQuickLook: MaintenanceOutcome(ok: true, result: L("Reset"))
        }
    }

    static func firstLine(_ text: String) -> String {
        clip(text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
    }

    private static func clip(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 140 ? String(trimmed.prefix(140)) + "…" : trimmed
    }
}
