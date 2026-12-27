import Foundation
import Synchronization

/// A file ClamAV flagged.
public struct DeepScanFinding: Sendable, Codable, Equatable, Identifiable {
    public var path: String
    /// The name of the signature that matched: "Win.Test.EICAR_HDB-1".
    public var signature: String

    public var id: String { path }

    public init(path: String, signature: String) {
        self.path = path
        self.signature = signature
    }
}

/// How one deep scan ended.
public struct DeepScanResult: Sendable, Codable, Equatable {
    public var finished: Date
    /// The places that were scanned, as the settings name them.
    public var folders: [String]
    /// Files in those places.
    public var filesScanned: Int
    public var seconds: Double
    public var findings: [DeepScanFinding]
    /// Files ClamAV could not open.
    public var unreadable: Int
    /// ClamAV met errors without naming the files. With `--infected` it hides most of them.
    public var hadErrors: Bool
    /// The user stopped it before the end.
    public var stopped: Bool
    /// Why it did not run to the end, if it did not. Then "nothing found" means nothing.
    public var failure: String?

    public init(
        finished: Date, folders: [String], filesScanned: Int = 0, seconds: Double = 0, findings: [DeepScanFinding] = [],
        unreadable: Int = 0, hadErrors: Bool = false, stopped: Bool = false, failure: String? = nil
    ) {
        self.finished = finished
        self.folders = folders
        self.filesScanned = filesScanned
        self.seconds = seconds
        self.findings = findings
        self.unreadable = unreadable
        self.hadErrors = hadErrors
        self.stopped = stopped
        self.failure = failure
    }
}

/// Where a running deep scan is.
public struct DeepScanProgress: Sendable, Equatable {
    /// Files in the places being scanned, once they have been counted.
    public var filesToRead: Int?
    public var findings: [DeepScanFinding]

    public init(filesToRead: Int? = nil, findings: [DeepScanFinding] = []) {
        self.filesToRead = filesToRead
        self.findings = findings
    }
}

/// How an update of ClamAV's signatures ended.
public struct SignatureUpdate: Sendable, Equatable {
    public var ok: Bool
    public var message: String

    public init(ok: Bool, message: String) {
        self.ok = ok
        self.message = message
    }
}

/// What the Deep scan panel shows before and after a run.
public struct DeepScanStatus: Sendable, Codable, Equatable {
    /// The one command that adds ClamAV. Sauber shows it and never runs it.
    public static let installCommand = "brew install clamav"

    /// `clamscan` was found.
    public var installed: Bool
    public var signaturesUpdated: Date?
    public var last: DeepScanResult?
    /// The paragraph at the top of the panel.
    public var summary: String

    public init(installed: Bool, signaturesUpdated: Date?, last: DeepScanResult?, summary: String) {
        self.installed = installed
        self.signaturesUpdated = signaturesUpdated
        self.last = last
        self.summary = summary
    }

    /// Signatures older than this are worth refreshing before a scan.
    public func signaturesAreStale(now: Date) -> Bool {
        guard installed else { return false }
        guard let signaturesUpdated else { return true }
        return now.timeIntervalSince(signaturesUpdated) > 2 * 86_400
    }

    public static func describe(installed: Bool, signaturesUpdated: Date?, last: DeepScanResult?, now: Date) -> DeepScanStatus {
        DeepScanStatus(
            installed: installed, signaturesUpdated: signaturesUpdated, last: last,
            summary: summary(installed: installed, signaturesUpdated: signaturesUpdated, last: last, now: now))
    }

    static func summary(installed: Bool, signaturesUpdated: Date?, last: DeepScanResult?, now: Date) -> String {
        guard installed else {
            return L("ClamAV is not installed. It is an optional second opinion that reads every file in the places you pick. Sauber does not install it; to add it yourself, run this in Terminal:")
        }
        var text: String
        if let signaturesUpdated {
            text = L("Reads every file in the places you pick, using open-source signatures updated \(age(signaturesUpdated, now: now)).")
        } else {
            text = L("Reads every file in the places you pick. ClamAV has no signatures yet: update them before the first scan.")
        }
        guard let last else { return text + Localization.gap + L("Not run yet.") }
        let when = ProtectionFormat.dayPhrase(last.finished, now: now)
        if let failure = last.failure {
            // The reason may or may not bring its own full stop; the sentence ends with one.
            let reason = failure.hasSuffix(".") ? String(failure.dropLast()) : failure
            text += Localization.gap + L("The last run \(when) did not finish: \(reason).")
            return last.findings.isEmpty ? text : text + Localization.gap + L("\(last.findings.count) findings so far.")
        }
        let found = last.findings.isEmpty ? L("nothing found") : L("\(last.findings.count) findings")
        let took = ProtectionFormat.duration(last.seconds)
        let files = L("\(last.filesScanned) files")
        if last.stopped {
            text += Localization.gap + L("Last run \(when): stopped after \(took), \(found) so far.")
        } else {
            text += Localization.gap + L("Last run \(when): \(files) in \(took), \(found).")
        }
        if last.unreadable > 0 {
            text += Localization.gap + L("\(last.unreadable) files could not be read.")
        } else if last.hadErrors {
            text += Localization.gap + L("Some files could not be read.")
        }
        return text
    }

    /// "today", "yesterday", "3 days ago", "on 3 Dec".
    static func age(_ date: Date, now: Date) -> String {
        let phrase = ProtectionFormat.dayPhrase(date, now: now)
        guard !ProtectionFormat.isRecent(date, now: now) else { return phrase }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        return days > 1 && days < 14 ? L("\(days) days ago") : phrase
    }
}

/// The optional deep scan: a wrapper around ClamAV, if the user has installed it. ClamAV
/// only reads. What it flags is listed; Sauber removes nothing on its own.
public struct ClamAV: Sendable {
    public let context: AppContext

    public init(context: AppContext) {
        self.context = context
    }

    private var store: ProtectionStateFile<DeepScanResult> {
        ProtectionStateFile("protection-deepscan.json", context: context)
    }

    /// `clamscan`, if it is installed. Never in the demo.
    public var scanner: URL? { context.isDemo ? nil : context.env.tool("clamscan") }
    /// `freshclam`, which downloads new signatures.
    public var updater: URL? { context.isDemo ? nil : context.env.tool("freshclam") }

    /// The last result and the state of the signatures. Reads a state file and a folder
    /// listing. A flagged file the user has removed since then is no longer listed.
    ///
    /// Reads the disk, so call `currentStatus()` from the main actor.
    public func status() -> DeepScanStatus {
        var status = DeepScanStatus.describe(
            installed: scanner != nil, signaturesUpdated: signaturesUpdated(), last: store.read(), now: context.env.now())
        let found = status.last?.findings ?? []
        let present = found.filter { !Self.isGone($0.path) }
        if present.count < found.count {
            status.last?.findings = present
            if status.installed {
                let gone = found.count - present.count
                status.summary += present.isEmpty
                    ? Localization.gap + L("Nothing it flagged is there any more.")
                    : Localization.gap + L("\(gone) flagged files are no longer there.")
            }
        }
        return status
    }

    /// `status()`, off the caller's actor.
    public func currentStatus() async -> DeepScanStatus { status() }

    /// Whether a file is certainly no longer there. One that cannot be looked at still counts
    /// as there.
    static func isGone(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) != 0 && (errno == ENOENT || errno == ENOTDIR)
    }

    /// When the newest signature file arrived, or nil if there is none.
    public func signaturesUpdated() -> Date? {
        guard let tool = scanner else { return nil }
        // The database sits beside the tool's prefix: Homebrew keeps it in var/lib/clamav,
        // MacPorts in share/clamav.
        var prefixes = [tool.deletingLastPathComponent().deletingLastPathComponent()]
        let resolved = tool.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        if resolved != prefixes[0] { prefixes.append(resolved) }
        var newest: Date?
        for prefix in prefixes {
            for folder in ["var/lib/clamav", "share/clamav"] {
                for file in FSScan.children(prefix.appendingPathComponent(folder)) where ["cvd", "cld", "cud"].contains(file.pathExtension) {
                    if let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date {
                        newest = max(newest ?? date, date)
                    }
                }
            }
        }
        return newest
    }

    /// The arguments for `clamscan`: every file below the folders, only infected files
    /// printed, no closing summary. Excluded folders are skipped.
    public static func arguments(folders: [URL], exclusions: [URL] = []) -> [String] {
        var out = ["-r", "--infected", "--no-summary"]
        for excluded in exclusions {
            let path = escaped(excluded.path)
            // One for a folder and everything in it, one for a single file.
            out.append("--exclude-dir=^\(path)(/|$)")
            out.append("--exclude=^\(path)$")
        }
        return out + folders.map(\.path)
    }

    /// A path as a pattern that matches only itself. ClamAV reads POSIX expressions.
    static func escaped(_ path: String) -> String {
        path.reduce(into: "") { out, character in
            if ".[]{}()*+?^$|\\".contains(character) { out.append("\\") }
            out.append(character)
        }
    }

    public enum Line: Sendable, Equatable {
        case finding(DeepScanFinding)
        /// A file ClamAV could not open.
        case unreadable
        /// `clamscan` itself gave up on something: no signatures, a bad option.
        case error(String)
        /// Its library complained. That can also be about one odd file, so on its own it does
        /// not mean the scan failed.
        case complaint(String)
        case other
    }

    /// Reads one line of `clamscan`'s output: "/path/file: Win.Test.EICAR_HDB-1 FOUND".
    public static func parse(line: String) -> Line {
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.hasSuffix(" FOUND"), let split = text.dropLast(6).range(of: ": ", options: .backwards) {
            let body = text.dropLast(6)
            let path = String(body[..<split.lowerBound]), signature = String(body[split.upperBound...])
            if path.hasPrefix("/"), !signature.isEmpty { return .finding(DeepScanFinding(path: path, signature: signature)) }
        }
        func after(_ prefix: String) -> String { text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces) }
        if text.hasPrefix("ERROR:") { return .error(after("ERROR:")) }
        if text.hasPrefix("LibClamAV Error:") { return .complaint(after("LibClamAV Error:")) }
        if text.hasPrefix("WARNING: Can't open file ") || text.hasSuffix(": Can't access file")
            || text.hasSuffix(": Can't open directory.") || text.hasSuffix(" ERROR") { return .unreadable }
        return .other
    }

    /// Scans the places in the settings. Streams what it finds, stops when the task is
    /// cancelled, and remembers the result.
    public func scan(progress: @escaping @Sendable (DeepScanProgress) -> Void = { _ in }) async -> DeepScanResult {
        let env = context.env
        let settings = context.settings.value
        let names = settings.deepScanFolders
        guard !context.isDemo else { return DeepScanResult(finished: env.now(), folders: names, failure: L("The demo does not scan.")) }
        guard let tool = scanner else {
            return DeepScanResult(finished: env.now(), folders: names, failure: L("ClamAV is not installed."))
        }
        let folders = names.map(env.expand).filter(FSScan.exists)
        guard !folders.isEmpty else {
            return DeepScanResult(finished: env.now(), folders: names, failure: L("None of the places to scan exist."))
        }
        let exclusions = settings.exclusions.map(env.expand)

        let started = Date()
        let collected = Collected()
        async let counted = Self.countAndReport(folders, exclusions: exclusions, into: collected, progress: progress)

        var failure: String?
        var status: Int32 = 0
        do {
            status = try await StreamingProcess.run(tool, Self.arguments(folders: folders, exclusions: exclusions), leavesCloudFiles: true) { line in
                switch Self.parse(line: line) {
                case .finding(let finding): progress(collected.add(finding))
                case .unreadable: collected.unreadable()
                case .error(let message): collected.error(message)
                case .complaint(let message): collected.complaint(message)
                case .other: break
                }
            }
        } catch {
            failure = "\(error)"
        }
        let stopped = Task.isCancelled
        let files = await counted
        let state = collected.snapshot()

        // clamscan ends with 0 (clean), 1 (something found) or 2 (errors). One file it may
        // not open is enough for a 2, and `--infected` hides which. When it never got going,
        // because it has no signatures or was given a bad option, it prints an "ERROR:" line.
        // Any other status means it was cut short: say so instead of "nothing found".
        let ranToTheEnd = switch status {
        case 0: true
        case 1: !state.findings.isEmpty
        case 2: state.lastError == nil
        default: false
        }
        if failure == nil, !stopped, !ranToTheEnd {
            failure = (state.lastComplaint ?? state.lastError).map { L("ClamAV stopped: \($0)") } ?? L("ClamAV ended with status \(String(status)).")
        }
        // A run that was cut short does not clear what the one before it flagged.
        var findings = state.findings
        if stopped || failure != nil {
            findings += (store.read()?.findings ?? []).filter { old in
                !Self.isGone(old.path) && !findings.contains { $0.path == old.path }
            }
        }
        let result = DeepScanResult(
            finished: env.now(), folders: names, filesScanned: files, seconds: Date().timeIntervalSince(started),
            findings: findings, unreadable: state.unreadable, hadErrors: status == 2, stopped: stopped, failure: failure)
        store.write(result)
        await context.log.record(ActivityEntry(
            date: env.now(), kind: .protection, title: L("Deep scan"),
            result: failure ?? (stopped ? L("Stopped before the end") : state.findings.isEmpty
                ? L("\(files) files") + ", " + L("nothing found")
                : L("\(files) files") + ", " + L("\(state.findings.count) findings")),
            items: state.findings.count,
            details: state.findings.map { ActivityDetail(path: "\($0.path): \($0.signature)", bytes: 0) }))
        return result
    }

    /// Runs `freshclam` to download new signatures. Uses the network; only ever started by
    /// the user.
    public func updateSignatures() async -> SignatureUpdate {
        guard !context.isDemo else { return SignatureUpdate(ok: false, message: L("The demo does not update.")) }
        guard let tool = updater else { return SignatureUpdate(ok: false, message: L("freshclam is not installed.")) }
        let collected = Collected()
        do {
            let status = try await StreamingProcess.run(tool, [], timeout: 900) { line in
                let text = line.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { collected.error(text) }
            }
            let said = collected.snapshot().lastError ?? ""
            if status == 0 { return SignatureUpdate(ok: true, message: L("ClamAV’s signatures are up to date.")) }
            if said.contains("freshclam.conf") {
                return SignatureUpdate(ok: false, message: L("freshclam has no configuration yet. In ClamAV’s etc folder, copy freshclam.conf.sample to freshclam.conf and remove its Example line."))
            }
            return SignatureUpdate(ok: false, message: said.isEmpty ? L("freshclam ended with status \(String(status)).") : L("freshclam said: \(said)"))
        } catch {
            return SignatureUpdate(ok: false, message: "\(error)")
        }
    }

    /// The files below the folders, for "412,880 files". Does not follow links or leave the volume.
    static func countFiles(in folders: [URL], exclusions: [URL]) async -> Int {
        let excluded = Set(exclusions.map { $0.standardizedFileURL.path })
        var count = 0
        for folder in folders {
            if Task.isCancelled { break }
            FSScan.walk(folder) { entry in
                if excluded.contains(entry.path) { return .skipChildren }
                if entry.kind == .file { count += 1 }
                return .proceed
            }
        }
        return count
    }

    private static func countAndReport(
        _ folders: [URL], exclusions: [URL], into collected: Collected, progress: @Sendable (DeepScanProgress) -> Void
    ) async -> Int {
        let n = await countFiles(in: folders, exclusions: exclusions)
        if !Task.isCancelled { progress(collected.count(n)) }
        return n
    }

    /// What the scan has gathered so far, shared between the thread that reads ClamAV's
    /// output and the task that counts files.
    private final class Collected: Sendable {
        struct State: Sendable {
            var findings: [DeepScanFinding] = []
            var unreadable = 0
            var lastError: String?
            var lastComplaint: String?
            var filesToRead: Int?
        }

        private let state = Mutex(State())

        func add(_ finding: DeepScanFinding) -> DeepScanProgress {
            state.withLock {
                if !$0.findings.contains(finding) { $0.findings.append(finding) }
                return DeepScanProgress(filesToRead: $0.filesToRead, findings: $0.findings)
            }
        }

        func count(_ files: Int) -> DeepScanProgress {
            state.withLock {
                $0.filesToRead = files
                return DeepScanProgress(filesToRead: files, findings: $0.findings)
            }
        }

        func unreadable() { state.withLock { $0.unreadable += 1 } }
        /// Remembers the last thing the tool complained about (or, for freshclam, said).
        func error(_ message: String) { state.withLock { $0.lastError = message } }
        func complaint(_ message: String) { state.withLock { $0.lastComplaint = message } }
        func snapshot() -> State { state.withLock { $0 } }
    }
}
