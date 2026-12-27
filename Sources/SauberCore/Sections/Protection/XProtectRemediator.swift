import Foundation

/// One result of one of XProtect Remediator's scanners, as macOS logged it.
public struct RemediatorRun: Sendable, Codable, Equatable, Hashable {
    public enum Outcome: String, Codable, Sendable {
        /// The scanner ran and found nothing.
        case clear
        /// The scanner found something.
        case found
        /// The scanner ran, but macOS did not say what it found.
        case unknown
    }

    public var date: Date
    /// The family of malware the scanner looks for: "Pirrit", "Adload".
    public var scanner: String
    public var outcome: Outcome
    /// What macOS said: "NoThreatDetected", "threat remediated".
    public var message: String

    public init(date: Date, scanner: String, outcome: Outcome, message: String = "") {
        self.date = date
        self.scanner = scanner
        self.outcome = outcome
        self.message = message
    }
}

/// What Sauber remembers of the Remediator's runs. The system log forgets them within a day,
/// so every reading is added to this.
public struct RemediatorHistory: Sendable, Codable, Equatable {
    public var lastRead: Date?
    public var runs: [RemediatorRun]

    public init(lastRead: Date? = nil, runs: [RemediatorRun] = []) {
        self.lastRead = lastRead
        self.runs = runs
    }

    /// Adds new runs, drops repeats and anything older than `keepDays`.
    public mutating func merge(_ new: [RemediatorRun], now: Date, keepDays: Int = 14) {
        let cutoff = now.addingTimeInterval(-Double(keepDays) * 86_400)
        var seen = Set<RemediatorRun>()
        runs = (runs + new).filter { $0.date >= cutoff && seen.insert($0).inserted }.sorted { $0.date < $1.date }
    }
}

/// The state of macOS's own background malware scan.
public struct RemediatorStatus: Sendable, Codable, Equatable {
    public var lastRun: Date?
    /// What the scans of the last week found. Empty when they found nothing.
    public var detections: [RemediatorRun]
    /// False when the system log could not be read, so only remembered runs are known.
    public var logReadable: Bool
    public var detail: String
    public var verdict: Attention

    public init(lastRun: Date?, detections: [RemediatorRun], logReadable: Bool, detail: String, verdict: Attention) {
        self.lastRun = lastRun
        self.detections = detections
        self.logReadable = logReadable
        self.detail = detail
        self.verdict = verdict
    }
}

/// Reads the system log. Given the moment to start from, returns what `log show` printed, or
/// nil if the log could not be read.
public typealias RemediatorLogSource = @Sendable (_ since: Date) async -> Data?

/// The command that reads the Remediator's results and the parser for what it prints.
public enum RemediatorLog {
    public static let subsystem = "com.apple.XProtectFramework.PluginAPI"
    /// The scanners are programs inside this app. XProtectBridgeService, which checks single
    /// programs as they run, logs the same kind of event from elsewhere: that is not a scan.
    static let scannerHome = "/XProtect.app/"
    /// Only the scanners' result events: a few lines a day.
    public static let predicate = "subsystem == \"\(subsystem)\" AND category BEGINSWITH \"XPEvent\""
        + " AND processImagePath CONTAINS \"\(scannerHome)\""

    /// The arguments for `/usr/bin/log`.
    public static func arguments(since: Date) -> [String] {
        ["show", "--style", "ndjson", "--info", "--start", "@\(Int(since.timeIntervalSince1970))", "--predicate", predicate]
    }

    /// The runs in the output of `log show --style ndjson`: one JSON object per line.
    public static func parse(_ data: Data) -> [RemediatorRun] {
        var runs: [RemediatorRun] = []
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  object["subsystem"] as? String == subsystem,
                  let category = object["category"] as? String, category.hasPrefix("XPEvent"),
                  let process = object["processImagePath"] as? String, process.contains(scannerHome),
                  let stamp = object["timestamp"] as? String, let date = date(stamp),
                  let result = outcome(of: object["eventMessage"] as? String ?? "")
            else { continue }
            runs.append(RemediatorRun(
                date: date, scanner: scanner(process),
                outcome: result.0, message: result.1))
        }
        return runs
    }

    /// What a logged message says about a scan, or nil if it is not a result.
    static func outcome(of message: String) -> (RemediatorRun.Outcome, String)? {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        // macOS can hide the message. Then the scan ran, and what it found is not said.
        if text == "<private>" { return (.unknown, "") }
        guard text.hasPrefix("{"), let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = object["status_message"] as? String
        else { return nil }
        let lower = status.lowercased()
        if lower.contains("nothreat") { return (.clear, status) }
        // "FailedToRemediate" also means there was something to remove.
        if lower.contains("threat") || lower.contains("remediat") { return (.found, words(status)) }
        // A scanner that was interrupted says nothing about the Mac.
        if lower.contains("cancel") { return nil }
        return (.unknown, words(status))
    }

    /// "/…/XProtectRemediatorPirrit" → "Pirrit".
    static func scanner(_ processPath: String) -> String {
        let name = (processPath as NSString).lastPathComponent
        let prefix = "XProtectRemediator"
        if name.hasPrefix(prefix), name.count > prefix.count { return String(name.dropFirst(prefix.count)) }
        return "XProtect"
    }

    /// "ThreatRemediated" → "threat remediated".
    static func words(_ camel: String) -> String {
        var out = ""
        for ch in camel {
            if ch.isUppercase, !out.isEmpty, out.last != " " { out.append(" ") }
            out.append(contentsOf: ch.lowercased())
        }
        return out
    }

    /// "2026-12-25 16:36:08.520779+0200", cut to whole seconds.
    static func date(_ stamp: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ssZ"
        // Drop the fraction: "…:08.520779+0200" → "…:08+0200".
        var text = stamp
        if let dot = text.firstIndex(of: "."), let zone = text[dot...].firstIndex(where: { $0 == "+" || $0 == "-" }) {
            text.removeSubrange(dot..<zone)
        }
        return f.date(from: text)
    }

    /// Runs `log show` on the real system. Nil in the demo, in tests and when it fails.
    public static func liveSource(_ env: SystemEnvironment) -> RemediatorLogSource {
        { since in
            guard !env.isDemo, env.isRealRoot, let tool = env.tool("log") else { return nil }
            guard let out = try? await ProcessRunner.run(tool, arguments(since: since), timeout: 90), out.ok else { return nil }
            return out.stdout
        }
    }
}

/// Reads new results from the log, adds them to what is remembered, and says where things stand.
public struct RemediatorReader: Sendable {
    public let context: AppContext
    public let source: RemediatorLogSource

    public init(context: AppContext, source: RemediatorLogSource? = nil) {
        self.context = context
        self.source = source ?? RemediatorLog.liveSource(context.env)
    }

    private var store: ProtectionStateFile<RemediatorHistory> {
        ProtectionStateFile("protection-remediator.json", context: context)
    }

    public func read() async -> RemediatorStatus {
        let now = context.env.now()
        // The demo reads no log and keeps no state.
        guard !context.isDemo else { return Self.status(history: RemediatorHistory(), logReadable: false, now: now) }
        var history = store.read() ?? RemediatorHistory()
        // A short window: from the last reading (with a little overlap), a day at most.
        let dayAgo = now.addingTimeInterval(-86_400)
        let since = max(history.lastRead.map { $0.addingTimeInterval(-300) } ?? dayAgo, dayAgo)
        let output = await source(since)
        if let output {
            history.merge(RemediatorLog.parse(output), now: now)
            history.lastRead = now
            store.write(history)
        }
        return Self.status(history: history, logReadable: output != nil, now: now)
    }

    /// The row's words for a history of runs.
    public static func status(history: RemediatorHistory, logReadable: Bool, now: Date) -> RemediatorStatus {
        let weekAgo = now.addingTimeInterval(-7 * 86_400)
        let detections = history.runs.filter { $0.outcome == .found && $0.date >= weekAgo }.sorted { $0.date > $1.date }
        let last = history.runs.map(\.date).max()

        if let newest = detections.first {
            var names: [String] = []
            for d in detections where !names.contains(d.scanner) { names.append(d.scanner) }
            let flagged = L("Apple’s background scan flagged \(ProtectionFormat.list(names)) \(ProtectionFormat.moment(newest.date, now: now))")
            return RemediatorStatus(
                lastRun: last, detections: detections, logReadable: logReadable,
                // What macOS itself said about it follows in brackets, as macOS worded it.
                detail: newest.message.isEmpty ? flagged : flagged + " (\(newest.message))",
                verdict: Attention(L("Found"), tone: .red))
        }

        // "Recent" is three days: the scan runs about once a day when the Mac is idle.
        if let last, last >= now.addingTimeInterval(-3 * 86_400) {
            let when = ProtectionFormat.moment(last, now: now)
            // One run is a burst of scanners. Look at the burst the newest result belongs to.
            let burst = history.runs.filter { $0.date >= last.addingTimeInterval(-2 * 3600) }
            if burst.contains(where: { $0.outcome == .clear }) {
                return RemediatorStatus(
                    lastRun: last, detections: [], logReadable: logReadable,
                    detail: L("Apple’s background scan ran \(when) and found nothing"),
                    verdict: Attention(L("Clear (nothing wrong)"), tone: .accent))
            }
            return RemediatorStatus(
                lastRun: last, detections: [], logReadable: logReadable,
                detail: L("Apple’s background scan ran \(when). macOS did not say what it found"),
                verdict: Attention(L("Ran"), tone: .neutral))
        }

        let detail: String
        if !logReadable {
            detail = L("Sauber could not read the system log, so it cannot tell when Apple’s background scan last ran")
        } else if let last {
            detail = L("Apple’s background scan last ran \(ProtectionFormat.dayPhrase(last, now: now)). It runs when the Mac is idle and plugged in")
        } else {
            detail = L("macOS logged no scan in the last day. It runs when the Mac is idle and plugged in")
        }
        return RemediatorStatus(
            lastRun: last, detections: [], logReadable: logReadable, detail: detail,
            verdict: Attention(L("No recent run"), tone: .neutral))
    }
}
