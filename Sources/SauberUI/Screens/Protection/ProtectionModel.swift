import AppKit
import Observation
import SauberCore
import SwiftUI

/// The model behind the Protection screen: the last security check, which privacy traces
/// are ticked, and the deep scan while it runs.
///
/// In the demo every action changes the model only: nothing on the disk is touched, no
/// program is started and the network is not used.
@Observable
public final class ProtectionModel: SectionModel {
    /// What the Deep scan panel is doing.
    public enum DeepActivity: Equatable {
        case idle
        case scanning(started: Date, progress: DeepScanProgress)
        /// Downloading new signatures with `freshclam`.
        case updating
    }

    public let section = SectionID.protection
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: ProtectionReport?

    /// The privacy traces the user ticked. Empty after every check: nothing is ever
    /// selected for the user.
    public private(set) var selectedTraces: Set<String> = []
    public private(set) var isClearing = false
    public private(set) var deepActivity: DeepActivity = .idle
    /// Traces are being cleared, or ClamAV or its updater is running.
    public var isWorking: Bool { isClearing || deepActivity != .idle }
    /// What the last action did, for the foot of the screen.
    public private(set) var notice: String?
    /// VirusTotal's verdicts, by the path of the file or app that was looked up.
    public private(set) var verdicts: [String: VirusTotalVerdict] = [:]
    public private(set) var hasVirusTotalKey = false
    public private(set) var keyError: String?
    /// The key is on its way to the Keychain or out of it.
    public private(set) var isChangingKey = false
    public private(set) var copiedInstallCommand = false

    private let scanner: ProtectionScanner
    private let secret: any SecretStoring
    private let fetcher: any VirusTotalFetching
    /// Counts scans, so a late progress message from an old one is ignored.
    private var generation = 0
    /// Changes when a clear starts and when it ends, so a check that overlaps one does not bring back what it removed.
    private var clears = 0
    /// Stops ClamAV when the app quits: a program Sauber started would otherwise run on.
    private var quitObserver: (any NSObjectProtocol)?
    private var deepTask: Task<Void, Never>?
    private var lookupTask: Task<Void, Never>?
    /// Kept between lookups: it remembers when it last asked, which keeps every run together
    /// under VirusTotal's limit, and what the answers were.
    private var virusTotal: VirusTotalClient?
    /// Counts what was asked of the Keychain, so a slow answer does not undo a newer one.
    @ObservationIgnored private var keyRequests = 0

    public convenience init(context: AppContext) {
        self.init(
            context: context, scanner: ProtectionScanner(context: context),
            secret: VirusTotalKey.store(for: context), fetcher: URLSessionVirusTotalFetcher())
    }

    /// With the parts that reach outside replaced, for tests.
    public init(context: AppContext, scanner: ProtectionScanner, secret: any SecretStoring, fetcher: any VirusTotalFetching) {
        self.context = context
        self.scanner = scanner
        self.secret = secret
        self.fetcher = fetcher
    }

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? { nil }

    // MARK: - The security check

    public func scan() async {
        if context.isDemo {
            loadDemo()
            return
        }
        generation += 1
        let mine = generation
        let clearsBefore = clears
        phase = .scanning("Reading Apple’s malware rules and scan results")
        var found = await scanner.scan { [weak self] text in
            Task { @MainActor in
                guard let self, self.generation == mine, self.phase.isScanning else { return }
                self.phase = .scanning(text)
            }
        }
        guard mine == generation else { return }
        if Task.isCancelled {
            phase = report == nil ? .idle : .ready
            return
        }
        if clears != clearsBefore, let current = report?.traces { found.traces = current }
        report = found
        selectedTraces = []
        notice = nil
        phase = .ready
        startLookups()
    }

    public func loadDemo() {
        report = .demo()
        selectedTraces = []
        notice = nil
        deepActivity = .idle
        phase = .ready
    }

    // MARK: - Privacy traces

    public var clearableTraces: [PrivacyTrace] { report?.traces.filter(\.clearable) ?? [] }
    public var chosenTraces: [PrivacyTrace] { clearableTraces.filter { selectedTraces.contains($0.id) } }
    public var chosenBytes: Int64 { chosenTraces.reduce(0) { $0 + ($1.bytes ?? 0) } }

    /// Settings can send what is cleaned to the Trash instead of deleting it.
    public var clearsToTrash: Bool { context.settings.value.cacheRemoval == .trash }

    public func isSelected(_ trace: PrivacyTrace) -> Bool { selectedTraces.contains(trace.id) }

    public func toggle(_ trace: PrivacyTrace) {
        guard trace.clearable, !isClearing else { return }
        if !selectedTraces.insert(trace.id).inserted { selectedTraces.remove(trace.id) }
        notice = nil
    }

    /// Clears the ticked traces through the clean engine, then looks at them again.
    public func clearSelectedTraces() async {
        await clear(traces: selectedTraces)
    }

    /// Clears these traces, whatever is ticked. Other ticks stay as they are.
    @discardableResult
    public func clear(traces ids: Set<String>) async -> CleanSummary {
        let chosen = clearableTraces.filter { ids.contains($0.id) }
        guard !chosen.isEmpty, !isClearing, var current = report else { return .nothing }
        if context.isDemo {
            let bytes = chosen.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }
            for i in current.traces.indices where ids.contains(current.traces[i].id) {
                current.traces[i].holds = "Cleared"
                current.traces[i].bytes = current.traces[i].bytes == nil ? nil : 0
            }
            report = current
            selectedTraces.subtract(ids)
            notice = bytes > 0
                ? "Cleared \(ByteFormat.string(bytes, units: context.settings.value.units)) of traces from \(ProtectionFormat.list(chosen.map(\.name), limit: 3))."
                : "The traces of \(ProtectionFormat.list(chosen.map(\.name), limit: 3)) were cleared."
            return CleanSummary(freedBytes: bytes, removedItems: chosen.count)
        }
        isClearing = true
        clears += 1
        let summary = await PrivacyTraceCleaner(context: context).clear(chosen)
        let fresh = await scanner.traces()
        report?.traces = fresh
        clears += 1
        selectedTraces.subtract(ids)
        notice = PrivacyTraceCleaner.describe(summary, traces: chosen, units: context.settings.value.units, toTrash: clearsToTrash)
        isClearing = false
        return summary
    }

    // MARK: - Deep scan

    public var isDeepScanning: Bool {
        if case .scanning = deepActivity { return true }
        return false
    }

    /// Starts ClamAV on the places in the settings. Does nothing if it is not installed.
    public func startDeepScan() {
        guard deepActivity == .idle, var current = report else { return }
        if context.isDemo {
            let now = Date()
            let last = DeepScanResult(
                finished: now, folders: context.settings.value.deepScanFolders, filesScanned: 412_880, seconds: 660)
            current.deepScan = DeepScanStatus.describe(installed: true, signaturesUpdated: now, last: last, now: now)
            report = current
            notice = "The deep scan read 412,880 files and found nothing."
            return
        }
        guard current.deepScan.installed else { return }
        notice = nil
        deepActivity = .scanning(started: Date(), progress: DeepScanProgress())
        let clam = ClamAV(context: context)
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopDeepScan() }
        }
        deepTask = Task { [weak self] in
            let result = await clam.scan { progress in
                Task { @MainActor in self?.deepScanMoved(progress) }
            }
            let status = await clam.currentStatus()
            self?.deepScanEnded(result, status: status)
        }
    }

    public func stopDeepScan() {
        deepTask?.cancel()
    }

    private func deepScanMoved(_ progress: DeepScanProgress) {
        guard case .scanning(let started, _) = deepActivity else { return }
        deepActivity = .scanning(started: started, progress: progress)
    }

    private func deepScanEnded(_ result: DeepScanResult, status: DeepScanStatus) {
        deepTask = nil
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        quitObserver = nil
        deepActivity = .idle
        report?.deepScan = status
        report?.decide(now: context.env.now())
        if let failure = result.failure {
            notice = "The deep scan did not finish: \(failure)"
        } else if result.stopped {
            notice = "The deep scan was stopped."
        } else if result.findings.isEmpty {
            notice = "The deep scan read \(ProtectionFormat.plural(result.filesScanned, "file")) and found nothing."
        } else {
            notice = "The deep scan flagged \(ProtectionFormat.plural(result.findings.count, "file")). Sauber leaves them where they are."
        }
        startLookups()
    }

    /// Runs `freshclam`. It downloads ClamAV's signatures, so it is only ever started here,
    /// by the user.
    public func updateSignatures() async {
        guard deepActivity == .idle, !context.isDemo, report != nil else { return }
        deepActivity = .updating
        notice = nil
        let clam = ClamAV(context: context)
        let update = await clam.updateSignatures()
        let status = await clam.currentStatus()
        report?.deepScan = status
        report?.decide(now: context.env.now())
        notice = update.message
        deepActivity = .idle
    }

    /// Puts the command that installs ClamAV on the pasteboard. Sauber never runs it.
    public func copyInstallCommand() {
        if !context.isDemo {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(DeepScanStatus.installCommand, forType: .string)
        }
        copiedInstallCommand = true
    }

    /// Looks for ClamAV again, for after the user has installed it.
    public func refreshDeepScanStatus() async {
        guard !context.isDemo, deepActivity == .idle, report != nil else { return }
        let status = await ClamAV(context: context).currentStatus()
        guard deepActivity == .idle else { return }
        report?.deepScan = status
        report?.decide(now: context.env.now())
    }

    // MARK: - VirusTotal

    /// Whether a key is saved. Asked only when the user opens the VirusTotal sheet, so the
    /// Keychain is not touched otherwise.
    ///
    /// The Keychain can stop to ask the user something before it answers. So this, saving
    /// and removing all wait for it away from the main actor, and the app stays usable.
    public func refreshKeyState() async {
        keyError = nil
        let secret = self.secret
        let mine = nextKeyRequest()
        let isSaved = await Task.detached { !(secret.read() ?? "").isEmpty }.value
        if mine == keyRequests { hasVirusTotalKey = isSaved }
    }

    /// Saves the key. True when it is in the Keychain.
    @discardableResult
    public func saveVirusTotalKey(_ key: String) async -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let secret = self.secret
        guard await changeKey({ try secret.save(trimmed) }) else { return false }
        hasVirusTotalKey = true
        startLookups()
        return true
    }

    public func removeVirusTotalKey() async {
        let secret = self.secret
        guard await changeKey({ try secret.remove() }) else { return }
        hasVirusTotalKey = false
        lookupTask?.cancel()
    }

    /// Runs one change to the Keychain and notes why it failed, if it did.
    private func changeKey(_ change: @escaping @Sendable () throws -> Void) async -> Bool {
        guard !isChangingKey else { return false }
        isChangingKey = true
        defer { isChangingKey = false }
        _ = nextKeyRequest()
        let problem = await Task.detached { () -> String? in
            do {
                try change()
                return nil
            } catch {
                return "\(error)"
            }
        }.value
        keyError = problem
        return problem == nil
    }

    private func nextKeyRequest() -> Int {
        keyRequests += 1
        return keyRequests
    }

    /// Call after the setting was switched: starts or stops the lookups.
    public func virusTotalSettingChanged() {
        if context.settings.value.virusTotalLookups {
            startLookups()
        } else {
            lookupTask?.cancel()
        }
    }

    /// Asks VirusTotal about what was flagged: files from the deep scan and apps whose
    /// signature fails. Off unless the user turned it on and saved a key. Only hashes are sent.
    private func startLookups() {
        lookupTask?.cancel()
        guard !context.isDemo, context.settings.value.virusTotalLookups, let report else { return }
        var targets: [(path: String, file: URL)] = []
        for finding in report.deepScan.last?.findings ?? [] {
            targets.append((finding.path, URL(fileURLWithPath: finding.path)))
        }
        for app in report.signatures.failing {
            if let program = FileHash.target(for: URL(fileURLWithPath: app.path)) { targets.append((app.path, program)) }
        }
        // Everything is asked about again: a file can have changed since the last look, and
        // the client answers from memory for a hash it knows.
        let waiting = targets.prefix(40)
        guard !waiting.isEmpty else { return }
        let secret = self.secret
        lookupTask = Task { [weak self] in
            // The Keychain can stop to ask the user, so it is read away from the main actor.
            let key = await Task.detached { secret.read() ?? "" }.value
            guard !Task.isCancelled, !key.isEmpty, let client = self?.client(for: key) else { return }
            for target in waiting {
                if Task.isCancelled { return }
                let verdict = await client.lookup(file: target.file)
                if Task.isCancelled { return }
                self?.verdicts[target.path] = verdict
                if verdict.keyRefused { return }
            }
        }
    }

    private func client(for key: String) -> VirusTotalClient {
        hasVirusTotalKey = true
        if let virusTotal, virusTotal.apiKey == key { return virusTotal }
        let client = VirusTotalClient(apiKey: key, fetcher: fetcher)
        virusTotal = client
        return client
    }

    // MARK: - Leaving the app

    /// Opens a pane of System Settings.
    public func openSettings(_ address: String?) {
        guard !context.isDemo, let address, let url = URL(string: address) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Shows a file in the Finder.
    public func reveal(_ path: String) {
        guard !context.isDemo else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
