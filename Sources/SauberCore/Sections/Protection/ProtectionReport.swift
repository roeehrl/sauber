import Foundation

/// What a security check found. Sauber checks when asked and on a schedule; it is not an
/// antivirus, and blocking in real time stays with macOS.
public struct ProtectionReport: SectionReport {
    public static let section = SectionID.protection

    /// How the sentence beside the big words begins.
    public enum Lead: String, Codable, Sendable {
        /// "No known malware" … "in 64 apps."
        case inChecked
        /// "Threat found" … "by Apple’s background scan."
        case byBackgroundScan
        /// "2 files flagged" … "by the deep scan."
        case byDeepScan
    }

    /// `items` is the number of apps whose signature was checked.
    public var totals: SectionTotals
    /// One line for the Overview: "No known malware in 58 apps".
    public var headline: String
    /// "Clear", or the problem.
    public var attention: Attention?

    /// When the check ran. Nil before the first one.
    public var checkedAt: Date?
    /// The big words at the top of the screen: "No known malware".
    public var figure: String
    public var lead: Lead
    /// Sentences about what deserves a look.
    public var notes: [String]

    public var rules: XProtectRules
    public var remediator: RemediatorStatus
    public var signatures: SignatureSummary
    public var protections: [SystemProtection]
    /// Never selected without the user asking.
    public var traces: [PrivacyTrace]
    public var deepScan: DeepScanStatus

    /// A report of nothing: what the screen shows before the first check.
    public init(totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil) {
        let notChecked = Attention("Not checked", tone: .neutral)
        self.totals = totals
        self.headline = headline
        self.attention = attention
        self.checkedAt = nil
        self.figure = "Not checked yet"
        self.lead = .inChecked
        self.notes = []
        self.rules = XProtectRules(version: nil, updated: nil, detail: "Apple’s built-in malware rules", verdict: notChecked)
        self.remediator = RemediatorStatus(
            lastRun: nil, detections: [], logReadable: false, detail: "The results of Apple’s own background scan", verdict: notChecked)
        self.signatures = SignatureSummary(
            checked: 0, trusted: 0, developerSigned: 0, failing: [],
            detail: "Whether every app is signed and its program unchanged since", verdict: notChecked)
        self.protections = SystemProtection.Kind.allCases.map { SystemProtection($0, .unknown) }
        self.traces = []
        self.deepScan = DeepScanStatus(installed: false, signaturesUpdated: nil, last: nil, summary: "")
    }

    public var appsChecked: Int { totals.items }
    public var protectionsOn: Int { protections.filter { $0.state == .on }.count }

    /// The sentence beside the big words. The screen adds what the Startup Items section
    /// knows: how many items it checked and whether one of them is worth a look.
    public func summary(startupItems: Int = 0, startupNote: String? = nil) -> String {
        guard checkedAt != nil else {
            return "A check reads Apple’s own results, every app’s signature and the protections of macOS. It changes nothing."
        }
        var checked = ProtectionFormat.plural(appsChecked, "app")
        if startupItems > 0 { checked += " and \(ProtectionFormat.plural(startupItems, "startup item"))" }
        var sentences: [String]
        switch lead {
        case .inChecked: sentences = ["in \(checked)."]
        case .byBackgroundScan: sentences = ["by Apple’s background scan. \(checked) were checked."]
        case .byDeepScan: sentences = ["by the deep scan. \(checked) were checked."]
        }
        sentences += notes
        if let startupNote, !startupNote.isEmpty { sentences.append(startupNote) }
        return sentences.joined(separator: " ")
    }

    /// Puts the parts of a check together and decides what the section says about itself.
    public static func assemble(
        rules: XProtectRules, remediator: RemediatorStatus, apps: [AppSignature], protections: [SystemProtection],
        traces: [PrivacyTrace], deepScan: DeepScanStatus, now: Date
    ) -> ProtectionReport {
        var report = ProtectionReport()
        report.checkedAt = now
        report.rules = rules
        report.remediator = remediator
        report.signatures = SignatureSummary.summarize(apps)
        report.protections = protections
        report.traces = traces
        report.deepScan = deepScan
        report.totals = SectionTotals(items: apps.count)
        report.decide(now: now)
        return report
    }

    /// Works out the headline, the flag and the summary from the parts. Called again when
    /// one part changes, such as after a deep scan.
    public mutating func decide(now: Date) {
        let apps = ProtectionFormat.plural(appsChecked, "app")
        // A file that matched is flagged even if the scan did not reach the end.
        let flagged = deepScan.last?.findings ?? []
        let failing = signatures.failing
        // Without these two macOS no longer keeps malware out, whatever a check finds today.
        let weakened = protections.filter { ($0.kind == .gatekeeper || $0.kind == .systemIntegrity) && $0.state == .off }
        notes = []

        if !remediator.detections.isEmpty {
            var names: [String] = []
            for d in remediator.detections where !names.contains(d.scanner) { names.append(d.scanner) }
            figure = "Threat found"
            lead = .byBackgroundScan
            headline = "Apple’s background scan flagged \(ProtectionFormat.list(names))"
            attention = Attention("Threat found", tone: .red)
            notes.append("It flagged \(ProtectionFormat.list(names)) \(ProtectionFormat.moment(remediator.detections[0].date, now: now)). \(remediator.detections.contains { $0.message.contains("fail") } ? "macOS could not remove all of it." : "macOS deals with what its own scan finds.")")
            if !flagged.isEmpty {
                notes.append("The deep scan flagged \(ProtectionFormat.plural(flagged.count, "file")) as well.")
            }
        } else if !flagged.isEmpty {
            figure = flagged.count == 1 ? "1 file flagged" : "\(ByteFormat.count(flagged.count)) files flagged"
            lead = .byDeepScan
            headline = "The deep scan flagged \(ProtectionFormat.plural(flagged.count, "file"))"
            attention = Attention(ProtectionFormat.plural(flagged.count, "finding"), tone: .red)
            notes.append("Look at \(flagged.count == 1 ? "it" : "them") before you open \(flagged.count == 1 ? "that file" : "those files"): a match can be a false alarm.")
        } else {
            figure = "No known malware"
            lead = .inChecked
            if failing.isEmpty {
                headline = appsChecked > 0 ? "No known malware in \(apps)" : "No known malware"
                // Rules that are old or missing are a gap in what macOS can recognise.
                attention = if rules.verdict.tone == .amber {
                    Attention("Rules \(rules.verdict.text.lowercased())", tone: .amber)
                } else if let first = weakened.first {
                    Attention(first.kind == .gatekeeper ? "Gatekeeper off" : "SIP off", tone: .amber)
                } else {
                    Attention("Clear", tone: .accent)
                }
            } else {
                headline = "\(ByteFormat.count(failing.count)) of \(apps) \(failing.count == 1 ? "has" : "have") no valid signature"
                attention = signatures.verdict
            }
        }
        if rules.verdict.tone == .amber {
            notes.append(rules.version == nil ? "Apple’s malware rules were not found." : "Apple’s malware rules are out of date.")
        }
        if !weakened.isEmpty {
            notes.append("\(ProtectionFormat.list(weakened.map(\.title))) \(weakened.count == 1 ? "is" : "are") off.")
        }
        if !failing.isEmpty {
            notes.append(failing.count == 1
                ? "\(failing[0].name) has no valid signature and is worth a look."
                : "\(ByteFormat.count(failing.count)) apps have no valid signature and are worth a look.")
        }
    }

    /// The sample data: the 58 apps of `ApplicationsReport.demo()`.
    public static func demo() -> ProtectionReport {
        let now = Date()
        let cal = Calendar.current
        let year = cal.component(.year, from: now)
        func day(_ month: Int, _ day: Int, hour: Int = 9, minute: Int = 0) -> Date {
            cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? now
        }
        let megabyte = Int64.megabyte

        var report = ProtectionReport(
            totals: SectionTotals(foundBytes: 0, safeBytes: 0, reviewBytes: 0, items: 58),
            headline: "No known malware in 58 apps",
            attention: Attention("Clear", tone: .accent))
        report.checkedAt = now.addingTimeInterval(-60)
        report.figure = "No known malware"
        report.lead = .inChecked
        report.notes = []
        report.rules = XProtectRules(
            version: "5380", updated: day(12, 16),
            detail: "Apple’s built-in malware rules, last updated 16 Dec",
            verdict: Attention("Up to date", tone: .accent))
        report.remediator = RemediatorStatus(
            lastRun: cal.date(bySettingHour: 3, minute: 12, second: 0, of: now), detections: [], logReadable: true,
            detail: "Apple’s background scan ran today at 03:12 and found nothing",
            verdict: Attention("Clear", tone: .accent))
        report.signatures = SignatureSummary(
            checked: 58, trusted: 55, developerSigned: 3, failing: [],
            detail: "55 apps notarised or from the App Store, 3 signed by their developer",
            verdict: Attention("Valid", tone: .accent))
        report.protections = [
            SystemProtection(.gatekeeper, .on),
            SystemProtection(.systemIntegrity, .on),
            SystemProtection(.fileVault, .on),
            SystemProtection(.securityUpdates, .on),
            SystemProtection(.firewall, .off),
        ]
        report.traces = [
            PrivacyTrace(
                id: "safari", name: "Safari", detail: "History, cookies, website data", holds: "1,204 sites",
                bytes: 212 * megabyte, requiresClosedApps: ["com.apple.Safari"],
                whatHappens: "Safari forgets the pages you visited and signs you out of websites. Bookmarks and passwords stay."),
            PrivacyTrace(
                id: "chrome", name: "Google Chrome", detail: "History, cookies, download list", holds: "2,871 sites",
                bytes: 388 * megabyte, requiresClosedApps: ["com.google.Chrome"],
                whatHappens: "Google Chrome forgets the pages you visited and its download list, and signs you out of websites. Bookmarks and passwords stay."),
            PrivacyTrace(
                id: "recentItems", name: "Recent items", detail: "Finder, Dock and Open Recent menus", holds: "214 entries",
                whatHappens: "The lists of recently opened apps, documents and servers are removed. The apps and documents themselves are not touched."),
            PrivacyTrace(
                id: "wifi", name: "Wi-Fi networks", detail: "19 have not been joined this year", holds: "23 saved",
                whatHappens: "This Mac forgets the networks it has not joined this year. It asks for their passwords again if you return."),
        ]
        report.deepScan = DeepScanStatus(
            installed: true, signaturesUpdated: now,
            last: DeepScanResult(
                finished: day(12, 23), folders: SauberSettings().deepScanFolders, filesScanned: 412_880, seconds: 660),
            summary: "Reads every file in the places you pick, using open-source signatures updated today. Last run on 23 Dec: 412,880 files in 11 minutes, nothing found.")
        return report
    }
}

/// The parts of a check that reach outside Sauber's own code: the Security framework, the
/// system log, macOS's status tools. Tests replace them.
public struct ProtectionProbes: Sendable {
    public var signatures: any CodeSignatureChecking
    public var remediatorLog: RemediatorLogSource
    public var protections: @Sendable () async -> [SystemProtection]
    public var wifi: WiFiSource

    public init(
        signatures: any CodeSignatureChecking, remediatorLog: @escaping RemediatorLogSource,
        protections: @escaping @Sendable () async -> [SystemProtection], wifi: @escaping WiFiSource
    ) {
        self.signatures = signatures
        self.remediatorLog = remediatorLog
        self.protections = protections
        self.wifi = wifi
    }

    /// The real thing, for the system `env` describes.
    public static func live(_ env: SystemEnvironment) -> ProtectionProbes {
        ProtectionProbes(
            signatures: SecurityCodeSignatureChecker(),
            remediatorLog: RemediatorLog.liveSource(env),
            protections: { await SystemProtectionReader(env: env).read() },
            wifi: WiFiNetworks.liveSource(env))
    }
}

public struct ProtectionScanner: Sendable {
    public let context: AppContext
    public let probes: ProtectionProbes

    public init(context: AppContext) {
        self.init(context: context, probes: .live(context.env))
    }

    public init(context: AppContext, probes: ProtectionProbes) {
        self.context = context
        self.probes = probes
    }

    /// Reads the disk, the system log and macOS's own status, and reports. It changes nothing
    /// on the Mac; the only thing it writes is its own note of the background scan's results.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> ProtectionReport {
        guard !context.isDemo else { return .demo() }
        let env = context.env
        progress("Reading Apple’s malware rules and scan results")
        async let remediator = RemediatorReader(context: context, source: probes.remediatorLog).read()
        async let protections = probes.protections()
        async let found = traces()
        let rules = XProtectRulesReader(env: env).read()
        let apps = await AppSignatureScanner(env: env, checker: probes.signatures).scan(progress: progress)
        progress("Looking at browser history and recent items")
        let traces = await found
        // A day of the system log can take half a minute to search.
        progress("Reading the results of Apple’s background scan")
        return ProtectionReport.assemble(
            rules: rules, remediator: await remediator, apps: apps, protections: await protections,
            traces: traces, deepScan: ClamAV(context: context).status(), now: env.now())
    }

    /// The privacy traces alone, for a fresh look after some were cleared.
    public func traces() async -> [PrivacyTrace] {
        guard !context.isDemo else { return ProtectionReport.demo().traces }
        return await PrivacyTraceScanner(
            env: context.env, exclusions: context.settings.value.exclusions, wifi: probes.wifi).scan()
    }
}
