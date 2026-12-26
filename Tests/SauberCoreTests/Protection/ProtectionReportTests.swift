import Foundation
import Testing
@testable import SauberCore

@Suite struct ProtectionReportTests {
    private let clearRules = XProtectRules(version: "5380", updated: Date(), detail: "rules", verdict: Attention("Up to date", tone: .accent))
    private let clearRemediator = RemediatorStatus(
        lastRun: Date(), detections: [], logReadable: true, detail: "ran", verdict: Attention("Clear", tone: .accent))
    private let noDeepScan = DeepScanStatus(installed: false, signaturesUpdated: nil, last: nil, summary: "")

    private func apps(_ count: Int, failing: [AppSignature] = []) -> [AppSignature] {
        (0..<count).map { AppSignature(path: "/Applications/A\($0).app", name: "A\($0)", kind: .notarized) } + failing
    }

    private func assemble(
        remediator: RemediatorStatus? = nil, apps: [AppSignature]? = nil, deepScan: DeepScanStatus? = nil
    ) -> ProtectionReport {
        ProtectionReport.assemble(
            rules: clearRules, remediator: remediator ?? clearRemediator, apps: apps ?? self.apps(64),
            protections: [SystemProtection(.gatekeeper, .on), SystemProtection(.firewall, .off)],
            traces: [], deepScan: deepScan ?? noDeepScan, now: Date())
    }

    @Test func theSampleDataReadsWell() {
        let demo = ProtectionReport.demo()
        #expect(demo.headline == "No known malware in 58 apps")
        #expect(demo.attention == Attention("Clear", tone: .accent))
        #expect(demo.totals.items == 58)
        #expect(demo.totals.foundBytes == 0)
        #expect(demo.figure == "No known malware")
        #expect(demo.summary(startupItems: 11, startupNote: "One unsigned startup script is worth a look.")
            == "in 58 apps and 11 startup items. One unsigned startup script is worth a look.")

        #expect(demo.rules.detail == "Apple’s built-in malware rules, last updated 16 Dec")
        #expect(demo.rules.verdict == Attention("Up to date", tone: .accent))
        #expect(demo.remediator.detail == "Apple’s background scan ran today at 03:12 and found nothing")
        #expect(demo.remediator.verdict == Attention("Clear", tone: .accent))
        #expect(demo.signatures.detail == "55 apps notarised or from the App Store, 3 signed by their developer")
        #expect(demo.signatures.verdict == Attention("Valid", tone: .accent))

        #expect(demo.protections.map(\.title) == ["Gatekeeper", "System Integrity Protection", "FileVault", "Security updates", "Firewall"])
        #expect(demo.protections.map(\.state) == [.on, .on, .on, .on, .off])
        #expect(demo.protectionsOn == 4)

        #expect(demo.traces.map(\.name) == ["Safari", "Google Chrome", "Recent items", "Wi-Fi networks"])
        #expect(demo.traces.map(\.detail) == [
            "History, cookies, website data", "History, cookies, download list",
            "Finder, Dock and Open Recent menus", "19 have not been joined this year",
        ])
        #expect(demo.traces.map(\.holds) == ["1,204 sites", "2,871 sites", "214 entries", "23 saved"])
        #expect(demo.traces.map { $0.bytes.map { ByteFormat.string($0) } ?? "" } == ["212 MB", "388 MB", "", ""])
        // The demo's rows name no file on any disk.
        #expect(demo.traces.allSatisfy { $0.files.isEmpty && $0.folders.isEmpty })

        #expect(demo.deepScan.installed)
        #expect(demo.deepScan.summary == "Reads every file in the places you pick, using open-source signatures updated today. Last run on 23 Dec: 412,880 files in 11 minutes, nothing found.")
        #expect(demo.deepScan.last?.folders.count == 4)
        // The screen shows this as "1 minute ago".
        #expect(Int(Date().timeIntervalSince(demo.checkedAt ?? .distantPast).rounded()) == 60)
    }

    @Test func aCleanCheckIsClear() {
        let report = assemble()
        #expect(report.attention == Attention("Clear", tone: .accent))
        #expect(report.headline == "No known malware in 64 apps")
        #expect(report.figure == "No known malware")
        #expect(report.totals.items == 64)
        #expect(report.summary() == "in 64 apps.")
        #expect(report.summary(startupItems: 14) == "in 64 apps and 14 startup items.")
        // A protection that is off is shown in its panel; it is not malware.
        #expect(report.protectionsOn == 1)
    }

    @Test func appsWithoutASignatureAreWorthALook() {
        let bad = AppSignature(path: "/Applications/Odd.app", name: "Odd", kind: .unsigned, problem: "not signed")
        let report = assemble(apps: apps(63, failing: [bad]))
        #expect(report.attention == Attention("1 unsigned", tone: .amber))
        #expect(report.headline == "1 of 64 apps has no valid signature")
        #expect(report.figure == "No known malware")
        #expect(report.summary() == "in 64 apps. Odd has no valid signature and is worth a look.")
        #expect(report.signatures.failing == [bad])
    }

    @Test func whatAppleFoundComesFirst() {
        let now = Date()
        let hit = RemediatorRun(date: now.addingTimeInterval(-3600), scanner: "Adload", outcome: .found, message: "threat remediated")
        let found = RemediatorReader.status(history: RemediatorHistory(runs: [hit]), logReadable: true, now: now)
        let flagged = DeepScanStatus.describe(
            installed: true, signaturesUpdated: now,
            last: DeepScanResult(finished: now, folders: [], filesScanned: 10, seconds: 5, findings: [DeepScanFinding(path: "/x", signature: "S")]),
            now: now)
        let report = assemble(remediator: found, deepScan: flagged)
        #expect(report.attention == Attention("Threat found", tone: .red))
        #expect(report.figure == "Threat found")
        #expect(report.headline == "Apple’s background scan flagged Adload")
        #expect(report.summary().hasPrefix("by Apple’s background scan. 64 apps were checked. It flagged Adload"))
        #expect(report.summary().hasSuffix("The deep scan flagged 1 file as well."))
    }

    @Test func deepScanFindingsAreRed() {
        let now = Date()
        let findings = [DeepScanFinding(path: "/a", signature: "S"), DeepScanFinding(path: "/b", signature: "T")]
        let flagged = DeepScanStatus.describe(
            installed: true, signaturesUpdated: now,
            last: DeepScanResult(finished: now, folders: [], filesScanned: 10, seconds: 5, findings: findings), now: now)
        let report = assemble(deepScan: flagged)
        #expect(report.attention == Attention("2 findings", tone: .red))
        #expect(report.figure == "2 files flagged")
        #expect(report.headline == "The deep scan flagged 2 files")
        #expect(report.summary().hasPrefix("by the deep scan. 64 apps were checked."))
    }

    @Test func aDeepScanThatFailedStillCountsWhatItFlagged() {
        let now = Date()
        func failed(_ findings: [DeepScanFinding]) -> DeepScanStatus {
            DeepScanStatus.describe(
                installed: true, signaturesUpdated: now,
                last: DeepScanResult(finished: now, folders: [], findings: findings, failure: "ClamAV was cut short."), now: now)
        }
        #expect(assemble(deepScan: failed([])).attention?.text == "Clear")
        #expect(failed([]).summary.contains("did not finish"))
        let flagged = failed([DeepScanFinding(path: "/a", signature: "S")])
        #expect(assemble(deepScan: flagged).attention == Attention("1 finding", tone: .red))
        #expect(flagged.summary.hasSuffix("1 finding so far."))
    }

    @Test func rulesThatAreOldOrMissingAreNotClear() {
        let now = Date()
        func report(version: String?, daysOld: Double) -> ProtectionReport {
            ProtectionReport.assemble(
                rules: XProtectRulesReader.describe(version: version, updated: now.addingTimeInterval(-daysOld * 86_400), now: now),
                remediator: clearRemediator, apps: apps(3), protections: [], traces: [], deepScan: noDeepScan, now: now)
        }
        #expect(report(version: "5100", daysOld: 90).attention == Attention("Rules out of date", tone: .amber))
        #expect(report(version: "5100", daysOld: 90).summary() == "in 3 apps. Apple’s malware rules are out of date.")
        #expect(report(version: nil, daysOld: 0).attention == Attention("Rules not found", tone: .amber))
        #expect(report(version: "5380", daysOld: 5).attention == Attention("Clear", tone: .accent))
    }

    @Test func gatekeeperOrSIPOffIsNotClear() {
        func report(_ kind: SystemProtection.Kind) -> ProtectionReport {
            ProtectionReport.assemble(
                rules: clearRules, remediator: clearRemediator, apps: apps(3), protections: [SystemProtection(kind, .off)],
                traces: [], deepScan: noDeepScan, now: Date())
        }
        #expect(report(.gatekeeper).attention == Attention("Gatekeeper off", tone: .amber))
        #expect(report(.systemIntegrity).attention == Attention("SIP off", tone: .amber))
        #expect(report(.systemIntegrity).summary() == "in 3 apps. System Integrity Protection is off.")
        #expect(report(.firewall).attention == Attention("Clear", tone: .accent))
    }

    @Test func beforeTheFirstCheckNothingIsClaimed() {
        let empty = ProtectionReport()
        #expect(empty.checkedAt == nil)
        #expect(empty.attention == nil)
        #expect(empty.headline.isEmpty)
        #expect(empty.figure == "Not checked yet")
        #expect(empty.protections.allSatisfy { $0.state == .unknown })
        #expect(empty.traces.isEmpty)
        #expect(!empty.summary().contains("No known malware"))
    }

    @Test func survivesBeingSavedAndRead() throws {
        let report = ProtectionReport.demo()
        let data = try JSONEncoder().encode(report)
        let back = try JSONDecoder().decode(ProtectionReport.self, from: data)
        #expect(back.headline == report.headline)
        #expect(back.traces == report.traces)
        #expect(back.protections == report.protections)
        #expect(back.signatures == report.signatures)
    }

    @Test func scansAFixtureFromEndToEnd() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let now = fx.env.now()
        for name in ["One", "Two", "Three"] { try fx.folder("/Applications/\(name).app") }
        try fx.folder("~/Applications/Mine.app")
        try fx.writePlist("/var/protected/xprotect/XProtect.bundle/Contents/Info.plist", [
            "CFBundleShortVersionString": "5380", "InstallationTime": now.addingTimeInterval(-86_400),
        ])
        try fx.writeHistory(
            "~/Library/Application Support/Google/Chrome/Default/History", create: "CREATE TABLE urls(id INTEGER PRIMARY KEY, url TEXT)",
            insert: "INSERT INTO urls(url) VALUES(?)", urls: ["https://a.example/", "https://b.example/"])
        let log = Data(remediatorLogLine(
            date: now.addingTimeInterval(-7200), process: "XProtectRemediatorPirrit",
            message: #"{"status_message":"NoThreatDetected","status_code":20}"#).utf8)

        let probes = ProtectionProbes.stub(
            signatures: StubSignatureChecker(kinds: ["Mine": .developer]), log: log,
            protections: [
                SystemProtection(.gatekeeper, .on), SystemProtection(.systemIntegrity, .on), SystemProtection(.fileVault, .off),
                SystemProtection(.securityUpdates, .on), SystemProtection(.firewall, .unknown),
            ],
            wifi: ["Home", "Office"])
        let said = ValueLog<String>()
        let report = await ProtectionScanner(context: fx.context, probes: probes).scan { said.add($0) }

        #expect(report.checkedAt == now)
        #expect(report.totals.items == 4)
        #expect(report.totals.foundBytes == 0)
        #expect(report.headline == "No known malware in 4 apps")
        #expect(report.attention == Attention("Clear", tone: .accent))
        #expect(report.rules.verdict.text == "Up to date")
        #expect(report.remediator.verdict.text == "Clear")
        #expect(report.signatures.detail == "3 apps notarised or from the App Store, 1 signed by their developer")
        #expect(report.protectionsOn == 3)
        #expect(report.traces.map(\.id) == ["chrome", "wifi"])
        #expect(report.traces.first?.holds == "2 sites")
        #expect(!report.deepScan.installed)
        #expect(!said.values.isEmpty)

        // Scanning removed nothing.
        #expect(fx.exists("~/Library/Application Support/Google/Chrome/Default/History"))
        #expect(fx.exists("/Applications/One.app"))
    }

    @Test func theDemoScanTouchesNothing() async {
        let asked = ValueLog<String>()
        struct Tripwire: CodeSignatureChecking {
            let asked: ValueLog<String>
            func check(_ app: URL) -> AppSignature {
                asked.add(app.path)
                return AppSignature(path: app.path, name: "x", kind: .broken)
            }
        }
        let probes = ProtectionProbes(
            signatures: Tripwire(asked: asked),
            remediatorLog: { _ in asked.add("log"); return nil },
            protections: { asked.add("protections"); return [] },
            wifi: { asked.add("wifi"); return nil })
        let context = AppContext.demo()
        let scanner = ProtectionScanner(context: context, probes: probes)
        let report = await scanner.scan()
        #expect(report.headline == "No known malware in 58 apps")
        let traces = await scanner.traces()
        #expect(traces.count == 4)
        #expect(asked.values.isEmpty)
        #expect(!FSScan.exists(context.paths.support))
    }
}
