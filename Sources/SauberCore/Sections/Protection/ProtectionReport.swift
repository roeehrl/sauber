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
        let notChecked = Attention(L("Not checked"), tone: .neutral)
        self.totals = totals
        self.headline = headline
        self.attention = attention
        self.checkedAt = nil
        self.figure = L("Not checked yet")
        self.lead = .inChecked
        self.notes = []
        self.rules = XProtectRules(version: nil, updated: nil, detail: L("Apple’s built-in malware rules"), verdict: notChecked)
        self.remediator = RemediatorStatus(
            lastRun: nil, detections: [], logReadable: false, detail: L("The results of Apple’s own background scan"), verdict: notChecked)
        self.signatures = SignatureSummary(
            checked: 0, trusted: 0, developerSigned: 0, failing: [],
            detail: L("Whether every app is signed and its program unchanged since"), verdict: notChecked)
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
            return L("A check reads Apple’s own results, every app’s signature and the protections of macOS. It changes nothing.")
        }
        // These follow the big words: "No known malware" "in 64 apps."
        let startup = startupItems > 0 ? L("\(startupItems) startup items") : nil
        var sentences: [String]
        switch (lead, startup) {
        case (.inChecked, nil): sentences = [L("in \(appsChecked) apps.")]
        case (.inChecked, let startup?): sentences = [L("in \(appsChecked) apps and \(startup).")]
        case (.byBackgroundScan, nil): sentences = [L("by Apple’s background scan. \(appsChecked) apps were checked.")]
        case (.byBackgroundScan, let startup?): sentences = [L("by Apple’s background scan. \(appsChecked) apps and \(startup) were checked.")]
        case (.byDeepScan, nil): sentences = [L("by the deep scan. \(appsChecked) apps were checked.")]
        case (.byDeepScan, let startup?): sentences = [L("by the deep scan. \(appsChecked) apps and \(startup) were checked.")]
        }
        sentences += notes
        if let startupNote, !startupNote.isEmpty { sentences.append(startupNote) }
        return sentences.joined(separator: Localization.gap)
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
        // A file that matched is flagged even if the scan did not reach the end.
        let flagged = deepScan.last?.findings ?? []
        let failing = signatures.failing
        // Without these two macOS no longer keeps malware out, whatever a check finds today.
        let weakened = protections.filter { ($0.kind == .gatekeeper || $0.kind == .systemIntegrity) && $0.state == .off }
        notes = []

        if !remediator.detections.isEmpty {
            var names: [String] = []
            for d in remediator.detections where !names.contains(d.scanner) { names.append(d.scanner) }
            figure = L("Threat found")
            lead = .byBackgroundScan
            headline = L("Apple’s background scan flagged \(ProtectionFormat.list(names))")
            attention = Attention(L("Threat found"), tone: .red)
            notes.append(L("It flagged \(ProtectionFormat.list(names)) \(ProtectionFormat.moment(remediator.detections[0].date, now: now)).") + Localization.gap
                + (remediator.detections.contains { $0.message.contains("fail") } ? L("macOS could not remove all of it.") : L("macOS deals with what its own scan finds.")))
            if !flagged.isEmpty {
                notes.append(L("The deep scan flagged \(flagged.count) files as well."))
            }
        } else if !flagged.isEmpty {
            figure = L("\(flagged.count) files flagged")
            lead = .byDeepScan
            headline = L("The deep scan flagged \(flagged.count) files")
            attention = Attention(L("\(flagged.count) findings"), tone: .red)
            // No number is shown, so one file or several is all a language has to tell apart.
            notes.append(flagged.count == 1
                ? L("Look at it before you open that file: a match can be a false alarm.")
                : L("Look at them before you open those files: a match can be a false alarm."))
        } else {
            figure = L("No known malware")
            lead = .inChecked
            if failing.isEmpty {
                headline = appsChecked > 0 ? L("No known malware in \(appsChecked) apps") : L("No known malware")
                // Rules that are old or missing are a gap in what macOS can recognise.
                attention = if rules.verdict.tone == .amber {
                    Attention(rules.version == nil ? L("Rules not found") : L("Rules out of date"), tone: .amber)
                } else if let first = weakened.first {
                    Attention(first.kind == .gatekeeper ? L("Gatekeeper off") : L("SIP off"), tone: .amber)
                } else {
                    Attention(L("Clear (nothing wrong)"), tone: .accent)
                }
            } else {
                headline = L("\(failing.count) of \(L("\(appsChecked) apps")) have no valid signature")
                attention = signatures.verdict
            }
        }
        if rules.verdict.tone == .amber {
            notes.append(rules.version == nil ? L("Apple’s malware rules were not found.") : L("Apple’s malware rules are out of date."))
        }
        if !weakened.isEmpty {
            notes.append(weakened.count == 1
                ? L("\(weakened[0].title) is off.")
                : L("\(ProtectionFormat.list(weakened.map(\.title))) are off."))
        }
        if !failing.isEmpty {
            notes.append(failing.count == 1
                ? L("\(failing[0].name) has no valid signature and is worth a look.")
                : L("\(failing.count) apps have no valid signature and are worth a look."))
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
            headline: L("No known malware in \(58) apps"),
            attention: Attention(L("Clear (nothing wrong)"), tone: .accent))
        report.checkedAt = now.addingTimeInterval(-60)
        report.figure = L("No known malware")
        report.lead = .inChecked
        report.notes = []
        report.rules = XProtectRules(
            version: "5380", updated: day(12, 16),
            detail: L("Apple’s built-in malware rules, last updated 16 Dec"),
            verdict: Attention(L("Up to date"), tone: .accent))
        report.remediator = RemediatorStatus(
            lastRun: cal.date(bySettingHour: 3, minute: 12, second: 0, of: now), detections: [], logReadable: true,
            detail: L("Apple’s background scan ran today at 03:12 and found nothing"),
            verdict: Attention(L("Clear (nothing wrong)"), tone: .accent))
        report.signatures = SignatureSummary(
            checked: 58, trusted: 55, developerSigned: 3, failing: [],
            detail: L("\(55) apps notarised or from the App Store") + ", " + L("\(3) signed by their developer"),
            verdict: Attention(L("Valid"), tone: .accent))
        report.protections = [
            SystemProtection(.gatekeeper, .on),
            SystemProtection(.systemIntegrity, .on),
            SystemProtection(.fileVault, .on),
            SystemProtection(.securityUpdates, .on),
            SystemProtection(.firewall, .off),
        ]
        report.traces = [
            PrivacyTrace(
                id: "safari", name: "Safari", detail: L("History, cookies, website data"), holds: L("\(1204) sites"),
                bytes: 212 * megabyte, requiresClosedApps: ["com.apple.Safari"],
                whatHappens: L("Safari forgets the pages you visited and signs you out of websites. Bookmarks and passwords stay.")),
            PrivacyTrace(
                id: "chrome", name: "Google Chrome", detail: L("History, cookies, download list"), holds: L("\(2871) sites"),
                bytes: 388 * megabyte, requiresClosedApps: ["com.google.Chrome"],
                whatHappens: L("Google Chrome forgets the pages you visited and its download list, and signs you out of websites. Bookmarks and passwords stay.")),
            PrivacyTrace(
                id: "recentItems", name: L("Recent items"), detail: L("Finder, Dock and Open Recent menus"), holds: L("\(214) entries"),
                whatHappens: L("The lists of recently opened apps, documents and servers are removed. The apps and documents themselves are not touched.")),
            PrivacyTrace(
                id: "wifi", name: L("Wi-Fi networks"), detail: L("19 have not been joined this year"), holds: L("\(23) saved"),
                whatHappens: L("This Mac forgets the networks it has not joined this year. It asks for their passwords again if you return.")),
        ]
        report.deepScan = DeepScanStatus(
            installed: true, signaturesUpdated: now,
            last: DeepScanResult(
                finished: day(12, 23), folders: SauberSettings().deepScanFolders, filesScanned: 412_880, seconds: 660),
            summary: L("Reads every file in the places you pick, using open-source signatures updated today. Last run on 23 Dec: 412,880 files in 11 minutes, nothing found."))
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
        progress(L("Reading Apple’s malware rules and scan results"))
        async let remediator = RemediatorReader(context: context, source: probes.remediatorLog).read()
        async let protections = probes.protections()
        async let found = traces()
        let rules = XProtectRulesReader(env: env).read()
        let apps = await AppSignatureScanner(env: env, checker: probes.signatures).scan(progress: progress)
        progress(L("Looking at browser history and recent items"))
        let traces = await found
        // A day of the system log can take half a minute to search.
        progress(L("Reading the results of Apple’s background scan"))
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
