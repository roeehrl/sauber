import Darwin
import Foundation
import Synchronization

/// Where the command writes. Tests hand in their own to read what was printed.
public struct CLIIO: Sendable {
    /// A line of the answer.
    public var out: @Sendable (String) -> Void
    /// A line about something that went wrong.
    public var err: @Sendable (String) -> Void
    /// What a scan is looking at right now. An empty text means "finished".
    public var progress: @Sendable (String) -> Void

    public init(
        out: @escaping @Sendable (String) -> Void, err: @escaping @Sendable (String) -> Void,
        progress: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.out = out
        self.err = err
        self.progress = progress
    }

    /// The terminal: answers on standard output, problems on standard error, and one line
    /// of progress on standard error when a person is watching.
    public static var standard: CLIIO {
        let line = ProgressLine()
        return CLIIO(
            out: { write($0 + "\n", to: STDOUT_FILENO) },
            err: { text in
                line.clear()
                write(text + "\n", to: STDERR_FILENO)
            },
            progress: { $0.isEmpty ? line.clear() : line.show($0) })
    }

    private static func write(_ text: String, to descriptor: Int32) {
        // A full disk or a closed pipe is no reason to crash in the middle of a clean.
        try? FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).write(contentsOf: Data(text.utf8))
    }
}

/// One line on the terminal that is written over as a scan moves on. Scanners report from
/// several threads at once and far more often than anyone can read, so it shows at most
/// ten changes a second and says nothing at all when the output is not a terminal.
private final class ProgressLine: Sendable {
    private struct State {
        var lastShown: TimeInterval = 0
        var showing = false
    }

    private let state = Mutex(State())
    private let isTerminal = isatty(STDERR_FILENO) != 0

    func show(_ text: String) {
        guard isTerminal else { return }
        let now = ProcessInfo.processInfo.systemUptime
        state.withLock { s in
            guard now - s.lastShown >= 0.1 else { return }
            s.lastShown = now
            s.showing = true
            // Back to the start of the line, clear it, write. No line break: the next
            // report writes over this one.
            let line = CLIText.plain(text)
            let shown = line.count > 76 ? "…" + line.suffix(75) : line
            try? FileHandle.standardError.write(contentsOf: Data("\r\u{1B}[2K\(shown)".utf8))
        }
    }

    func clear() {
        guard isTerminal else { return }
        state.withLock { s in
            guard s.showing else { return }
            s.showing = false
            try? FileHandle.standardError.write(contentsOf: Data("\r\u{1B}[2K".utf8))
        }
    }
}

/// The `sauber` command: reads the arguments, does the work, prints the answer and says
/// how it ended. Everything it uses can be replaced, so it can be tested without scanning
/// a real disk or posting a real notification.
public struct SauberCLI: Sendable {
    /// Scans the given sections. `scheduled` is the weekly scan, which nobody watches.
    public typealias Scan = @Sendable (
        AppContext, [SectionID], _ scheduled: Bool, _ progress: @escaping @Sendable (String) -> Void
    ) async -> ScanOutcome

    public let context: AppContext
    public var io: CLIIO
    public var scan: Scan
    /// Shows a notice to the user after a scheduled scan.
    public var notify: @Sendable (ScheduledNotice) async -> Void
    /// `sauber update`.
    public var update: @Sendable ([String], AppContext) async -> Int32

    /// `scan` nil runs the sections' own scanners. `running` lists the command lines of the
    /// running programs for the cleans that follow them, or nil when they cannot be listed.
    public init(
        context: AppContext,
        io: CLIIO = .standard,
        scan: Scan? = nil,
        notify: (@Sendable (ScheduledNotice) async -> Void)? = nil,
        update: @escaping @Sendable ([String], AppContext) async -> Int32 = { arguments, context in
            await UpdateCLI.run(arguments: arguments, context: context)
        },
        running: @escaping @Sendable (SystemEnvironment) async -> [String]? = { await InUse.runningCommands($0) }
    ) {
        self.context = context
        self.io = io
        self.scan = scan ?? { context, sections, scheduled, progress in
            await SectionScan.run(
                context: context, sections: sections, scheduled: scheduled, running: running, progress: progress)
        }
        let env = context.env
        self.notify = notify ?? { notice in await UserNotifier.post(notice, env: env) }
        self.update = update
    }

    /// Runs one command. `arguments` are the words after the program's name. Returns the
    /// exit status.
    public func run(_ arguments: [String]) async -> Int32 {
        let command: CLICommand
        do {
            command = try CLIParser.parse(arguments)
        } catch {
            io.err("sauber: \(error.message)")
            io.err(error.usage)
            return CLIExit.usage.rawValue
        }
        switch command {
        case .help(let topic):
            io.out(CLIHelp.text(topic: topic))
            return CLIExit.ok.rawValue
        case .version:
            io.out("sauber \(AppInfo.version)")
            return CLIExit.ok.rawValue
        case .mcp:
            return await AgentRelay.runCommand(context: context)
        case .update(let rest):
            return await update(rest, context)
        case .scan(let json, let scheduled):
            return await runScan(json: json, scheduled: scheduled).rawValue
        case .clean(let mode, let json):
            return await runClean(mode: mode, json: json).rawValue
        }
    }

    /// Where a scan reports what it is looking at: the terminal's progress line, or
    /// nowhere when the answer must be the only thing written.
    private func progress(unless quiet: Bool) -> @Sendable (String) -> Void {
        if quiet { return { _ in } }
        return io.progress
    }

    /// Removes what the scan selected, section by section. Everything goes through the clean
    /// engine, which checks every path again, skips what belongs to an open app and writes
    /// the log. What a running program is using is not even handed to it.
    private func clean(_ outcome: ScanOutcome, dryRun: Bool, logTitle: String) async -> CleanSummary {
        var summary = CleanSummary(dryRun: dryRun)
        for cleaner in outcome.cleaners {
            if Task.isCancelled { break }
            summary.merge(await cleaner(dryRun, logTitle: logTitle))
        }
        return summary
    }

    /// Stopped by the user (Control-C) or by macOS. What was scanned up to then is only a
    /// part of the disk, so nothing is made of it.
    private func stopped() -> CLIExit {
        io.err("sauber: stopped")
        return .interrupted
    }

    // MARK: - scan

    private func runScan(json: Bool, scheduled: Bool) async -> CLIExit {
        // A scheduled scan has nobody watching, and JSON must be the only thing printed.
        let quiet = json || scheduled
        let outcome = await scan(context, SectionScan.scanned, scheduled, progress(unless: quiet))
        io.progress("")
        if Task.isCancelled { return stopped() }

        var record = ScheduledScanRecord(result: outcome.result)
        var exit = CLIExit.ok
        if scheduled {
            exit = await finishScheduled(outcome, record: &record)
        }

        let units = context.settings.value.units
        if json {
            // A scheduled scan prints what it saved. A plain scan prints the result alone.
            io.out(scheduled ? CLIText.json(record) : CLIText.json(outcome.result))
        } else {
            CLIText.scan(outcome.result, units: units).forEach(io.out)
            if let cleaned = record.cleaned {
                io.out("")
                CLIText.clean(cleaned, units: units, toTrash: context.settings.value.cacheRemoval == .trash).forEach(io.out)
                CLIText.failures(cleaned).forEach { io.err("sauber: could not remove \($0)") }
            }
        }
        return exit
    }

    /// The extra steps of the weekly scan: clean if Settings says so, save the result,
    /// write the log, tell the user. In the demo none of them touch anything.
    private func finishScheduled(_ outcome: ScanOutcome, record: inout ScheduledScanRecord) async -> CLIExit {
        let settings = context.settings.value
        var exit = CLIExit.ok

        // With exclusions that could not be read, nobody knows what has to stay.
        if settings.afterScheduledScan == .cleanSafe, context.settings.isTrustworthy, outcome.hasSomethingToClean,
           !context.isDemo {
            let cleaned = await clean(outcome, dryRun: false, logTitle: "Scheduled clean")
            record.cleaned = cleaned
            if cleaned.outcomes.contains(where: { !$0.failures.isEmpty }) { exit = .failed }
        }
        record.notice = ScheduledNotice.compose(result: outcome.result, cleaned: record.cleaned, settings: settings)
        guard !context.isDemo else { return exit }

        do {
            try record.write(context)
        } catch {
            io.err("sauber: could not save the result: \(error.localizedDescription)")
            exit = .failed
        }
        let safe = outcome.result.safeBytes
        await context.log.record(ActivityEntry(
            kind: .scan, title: "Scheduled scan",
            result: "\(ByteFormat.string(safe, units: settings.units)) safe to clear", bytes: safe))
        if let notice = record.notice {
            await notify(notice)
        }
        return exit
    }

    // MARK: - clean

    private func runClean(mode: CLICommand.CleanMode, json: Bool) async -> CLIExit {
        if mode == .explain {
            CLIText.cleanExplanation.forEach(io.out)
            return .notConfirmed
        }
        guard mode == .dryRun || context.settings.isTrustworthy else {
            io.err("sauber: the list of excluded paths could not be read, so nothing was removed. "
                + "Open Sauber, look at Settings, Exclusions, and confirm the list.")
            return .failed
        }
        let outcome = await scan(context, SectionScan.cleaned, false, progress(unless: json))
        io.progress("")
        if Task.isCancelled { return stopped() }
        let summary = await clean(
            outcome, dryRun: mode == .dryRun, logTitle: SectionCleaner.defaultLogTitle)
        if json {
            io.out(CLIText.json(summary))
        } else {
            let settings = context.settings.value
            CLIText.clean(summary, units: settings.units, toTrash: settings.cacheRemoval == .trash).forEach(io.out)
            CLIText.failures(summary).forEach { io.err("sauber: could not remove \($0)") }
        }
        // Stopped half way: what was removed up to then is printed and in the log.
        if Task.isCancelled { return stopped() }
        return summary.outcomes.contains { !$0.failures.isEmpty } ? .failed : .ok
    }
}
