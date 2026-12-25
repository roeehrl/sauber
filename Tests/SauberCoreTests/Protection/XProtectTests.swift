import Foundation
import Synchronization
import Testing
@testable import SauberCore

@Suite struct XProtectRulesTests {
    private let day: TimeInterval = 86_400

    @Test func readsTheCopyInUseAndItsInstallDate() throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let now = fx.env.now()
        let installed = now.addingTimeInterval(-7 * day)
        try fx.writePlist("/var/protected/xprotect/XProtect.bundle/Contents/Info.plist", [
            "CFBundleIdentifier": "com.apple.XProtect", "CFBundleShortVersionString": "5380", "InstallationTime": installed,
        ])
        try fx.writePlist("/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist", [
            "CFBundleShortVersionString": "5371",
        ])

        let rules = XProtectRulesReader(env: fx.env).read()
        #expect(rules.version == "5380")
        #expect(abs((rules.updated ?? .distantPast).timeIntervalSince(installed)) < 1)
        #expect(rules.verdict == Attention("Up to date", tone: .accent))
        #expect(rules.detail == "Apple’s built-in malware rules, last updated \(ProtectionFormat.day(installed, now: now))")
    }

    @Test func fallsBackToTheSystemCopyAndItsVersionFile() throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try fx.writePlist("/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/version.plist", [
            "CFBundleShortVersionString": "5290", "ProjectName": "XProtectPlist",
        ])
        let rules = XProtectRulesReader(env: fx.env).read()
        #expect(rules.version == "5290")
        // The file was written a moment ago, so the rules count as fresh.
        #expect(rules.verdict.text == "Up to date")
    }

    @Test func theHigherVersionWins() throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try fx.writePlist("/var/protected/xprotect/XProtect.bundle/Contents/Info.plist", ["CFBundleShortVersionString": "5300"])
        try fx.writePlist("/Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Info.plist", ["CFBundleShortVersionString": "5380"])
        #expect(XProtectRulesReader(env: fx.env).read().version == "5380")
    }

    @Test func oldRulesAreFlagged() {
        let now = Date()
        let stale = XProtectRulesReader.describe(version: "5100", updated: now.addingTimeInterval(-60 * day), now: now)
        #expect(stale.verdict == Attention("Out of date", tone: .amber))
        let fresh = XProtectRulesReader.describe(version: "5380", updated: now.addingTimeInterval(-40 * day), now: now)
        #expect(fresh.verdict.tone == .accent)
    }

    @Test func missingRulesAreSaidSoAndNeverCalledUpToDate() throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let rules = XProtectRulesReader(env: fx.env).read()
        #expect(rules.version == nil)
        #expect(rules.verdict == Attention("Not found", tone: .amber))
    }
}

@Suite struct RemediatorTests {
    private let hour: TimeInterval = 3600
    private let clear = #"{"caused_by":[],"execution_duration":2.9e-05,"status_message":"NoThreatDetected","status_code":20}"#
    private let threat = #"{"caused_by":[],"execution_duration":0.41,"status_message":"ThreatRemediated","status_code":21}"#

    /// A real line from macOS 27. XProtectBridgeService checks single programs as they run;
    /// it is not the background scan, although the event looks the same.
    private let bridgeLine = #"{"timezoneName":"","messageType":"Info","eventType":"logEvent","source":null,"formatString":"%s","userID":0,"subsystem":"com.apple.XProtectFramework.PluginAPI","category":"XPEvent","threadID":127557032,"processImagePath":"\/System\/Library\/PrivateFrameworks\/XprotectFramework.framework\/Versions\/A\/XPCServices\/XProtectBridgeService.xpc\/Contents\/MacOS\/XProtectBridgeService","senderImagePath":"\/Library\/Apple\/System\/Library\/CoreServices\/XProtect.app\/Contents\/Resources\/libXProtectPayloads.dylib","timestamp":"2026-12-25 16:36:08.520779+0200","eventMessage":"<private>","processID":22040}"#

    @Test func parsesTheScannersResults() {
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let lines = [
            remediatorLogLine(date: when, process: "XProtectRemediatorPirrit", message: clear),
            remediatorLogLine(date: when.addingTimeInterval(2), process: "XProtectRemediatorAdload", message: threat),
            remediatorLogLine(date: when.addingTimeInterval(4), process: "XProtectRemediatorTrovi", message: #"{"status_message":"FailedToRemediate","status_code":22}"#),
            // A scanner that was interrupted says nothing about the Mac.
            remediatorLogLine(date: when, process: "XProtectRemediatorEicar", message: #"{"status_message":"PluginCancelled","status_code":30}"#),
            // Other categories and plain chatter are not results.
            remediatorLogLine(date: when, process: "XProtectRemediatorPirrit", message: clear, category: "connection"),
            remediatorLogLine(date: when, process: "XProtectRemediatorPirrit", message: "Starting up"),
            #"{"count":5,"finished":1}"#,
            "not json at all",
        ]
        let runs = RemediatorLog.parse(Data(lines.joined(separator: "\n").utf8))
        #expect(runs == [
            RemediatorRun(date: when, scanner: "Pirrit", outcome: .clear, message: "NoThreatDetected"),
            RemediatorRun(date: when.addingTimeInterval(2), scanner: "Adload", outcome: .found, message: "threat remediated"),
            RemediatorRun(date: when.addingTimeInterval(4), scanner: "Trovi", outcome: .found, message: "failed to remediate"),
        ])
    }

    @Test func aHiddenMessageStillCountsAsARun() {
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let line = remediatorLogLine(date: when, process: "XProtectRemediatorPirrit", message: "<private>")
        #expect(RemediatorLog.parse(Data(line.utf8)) == [RemediatorRun(date: when, scanner: "Pirrit", outcome: .unknown)])
    }

    @Test func checksOfSingleProgramsAreNotABackgroundScan() {
        #expect(RemediatorLog.parse(Data(bridgeLine.utf8)).isEmpty)
        #expect(RemediatorLog.predicate.contains(#"processImagePath CONTAINS "/XProtect.app/""#))
    }

    @Test func readsTheLogsTimestamps() {
        // 16:36:08 at +0200.
        #expect(RemediatorLog.date("2026-12-25 16:36:08.520779+0200") == Date(timeIntervalSince1970: 1_798_209_368))
        #expect(RemediatorLog.date("yesterday") == nil)
    }

    @Test func theCommandIsNarrow() {
        let args = RemediatorLog.arguments(since: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(args.first == "show")
        #expect(args.contains("@1800000000"))
        #expect(args.last == RemediatorLog.predicate)
        #expect(args.last?.hasPrefix(#"subsystem == "com.apple.XProtectFramework.PluginAPI" AND category BEGINSWITH "XPEvent""#) == true)
    }

    @Test func saysClearFoundRanOrNoRecentRun() {
        let now = Date()
        func status(_ runs: [RemediatorRun], readable: Bool = true) -> RemediatorStatus {
            RemediatorReader.status(history: RemediatorHistory(lastRead: now, runs: runs), logReadable: readable, now: now)
        }
        let recent = now.addingTimeInterval(-2 * hour)

        let clear = status([RemediatorRun(date: recent, scanner: "Pirrit", outcome: .clear)])
        #expect(clear.verdict == Attention("Clear", tone: .accent))
        #expect(clear.detail == "Apple’s background scan ran \(ProtectionFormat.moment(recent, now: now)) and found nothing")
        #expect(clear.detections.isEmpty)

        let found = status([
            RemediatorRun(date: recent, scanner: "Pirrit", outcome: .clear),
            RemediatorRun(date: recent, scanner: "Adload", outcome: .found, message: "threat remediated"),
        ])
        #expect(found.verdict == Attention("Found", tone: .red))
        #expect(found.detail.contains("flagged Adload"))
        #expect(found.detections.count == 1)

        // A detection stays on the row for a week, even after later clean runs.
        let earlier = status([
            RemediatorRun(date: now.addingTimeInterval(-5 * 24 * hour), scanner: "Adload", outcome: .found),
            RemediatorRun(date: recent, scanner: "Adload", outcome: .clear),
        ])
        #expect(earlier.verdict.tone == .red)

        let hidden = status([RemediatorRun(date: recent, scanner: "XProtect", outcome: .unknown)])
        #expect(hidden.verdict == Attention("Ran", tone: .neutral))
        #expect(!hidden.detail.contains("found nothing"))

        let old = status([RemediatorRun(date: now.addingTimeInterval(-6 * 24 * hour), scanner: "Pirrit", outcome: .clear)])
        #expect(old.verdict == Attention("No recent run", tone: .neutral))

        #expect(status([]).verdict.text == "No recent run")
        let unreadable = status([], readable: false)
        #expect(unreadable.verdict.text == "No recent run")
        #expect(unreadable.detail.contains("could not read the system log"))
    }

    @Test func remembersResultsAfterTheLogForgetsThem() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let now = fx.env.now()
        let ran = now.addingTimeInterval(-3 * hour)
        let log = Data(remediatorLogLine(date: ran, process: "XProtectRemediatorPirrit", message: clear).utf8)

        let first = await RemediatorReader(context: fx.context, source: { _ in log }).read()
        #expect(first.verdict.text == "Clear")
        #expect(fx.exists("~/Library/Application Support/Sauber/state/protection-remediator.json"))

        // The log has moved on: nothing new, and the same line again must not count twice.
        let again = await RemediatorReader(context: fx.context, source: { _ in log }).read()
        #expect(again == first)
        let empty = await RemediatorReader(context: fx.context, source: { _ in Data() }).read()
        #expect(empty.verdict.text == "Clear")
        #expect(abs((empty.lastRun ?? .distantPast).timeIntervalSince(ran)) < 1.5)

        // The log cannot be read at all: what is remembered still stands, and it is said.
        let blind = await RemediatorReader(context: fx.context, source: { _ in nil }).read()
        #expect(blind.verdict.text == "Clear")
        #expect(!blind.logReadable)
    }

    @Test func asksOnlyForAShortWindow() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let now = fx.env.now()
        let asked = Recorder<Date>()
        _ = await RemediatorReader(context: fx.context, source: { since in asked.add(since); return Data() }).read()
        _ = await RemediatorReader(context: fx.context, source: { since in asked.add(since); return Data() }).read()
        let windows = asked.values.map { now.timeIntervalSince($0) }
        // First a day, then only since the last reading (with five minutes of overlap).
        #expect(abs(windows[0] - 86_400) < 1)
        #expect(abs(windows[1] - 300) < 2)
    }

    @Test func theDemoNeverReadsOrWrites() async {
        let context = AppContext.demo()
        let touched = Recorder<Date>()
        let status = await RemediatorReader(context: context, source: { since in touched.add(since); return nil }).read()
        #expect(status.verdict.text == "No recent run")
        #expect(touched.values.isEmpty)
        #expect(!FSScan.exists(context.paths.state))
    }
}

@Suite struct SystemProtectionTests {
    @Test func gatekeeper() {
        #expect(SystemProtectionParser.gatekeeper("assessments enabled\n") == .on)
        #expect(SystemProtectionParser.gatekeeper("assessments disabled\n") == .off)
        #expect(SystemProtectionParser.gatekeeper("") == .unknown)
    }

    @Test func systemIntegrityProtection() {
        #expect(SystemProtectionParser.systemIntegrity("System Integrity Protection status: enabled.\n").state == .on)
        #expect(SystemProtectionParser.systemIntegrity("System Integrity Protection status: disabled.\n").state == .off)
        let custom = """
        System Integrity Protection status: unknown (Custom Configuration).

        Configuration:
        \tApple Internal: disabled
        \tKext Signing: disabled
        \tFilesystem Protections: enabled

        This is an unsupported configuration, likely to break in the future and leave your machine in an unknown state.
        """
        #expect(SystemProtectionParser.systemIntegrity(custom).state == .off)
        #expect(SystemProtectionParser.systemIntegrity(custom).note == "Custom configuration")
        #expect(SystemProtectionParser.systemIntegrity("csrutil: command not found").state == .unknown)
    }

    @Test func fileVault() {
        #expect(SystemProtectionParser.fileVault("FileVault is On.\n").state == .on)
        #expect(SystemProtectionParser.fileVault("FileVault is Off.\n").state == .off)
        let encrypting = SystemProtectionParser.fileVault("FileVault is On.\nEncryption in progress: Percent completed = 12\n")
        #expect(encrypting.state == .on)
        #expect(encrypting.note == "Encryption in progress")
        let decrypting = SystemProtectionParser.fileVault("FileVault is Off.\nDecryption in progress: Percent completed = 60\n")
        #expect(decrypting.state == .off)
        #expect(SystemProtectionParser.fileVault("Error: unable to read").state == .unknown)
    }

    @Test func firewall() {
        #expect(SystemProtectionParser.firewall("Firewall is disabled. (State = 0)\n") == .off)
        #expect(SystemProtectionParser.firewall("Firewall is enabled. (State = 1)\n") == .on)
        #expect(SystemProtectionParser.firewall("Firewall is set to block all non-essential incoming connections. (State = 2)\n") == .on)
        #expect(SystemProtectionParser.firewall("") == .unknown)
    }

    @Test func securityUpdates() {
        // The keys as they are on this Mac: everything on.
        #expect(SystemProtectionParser.securityUpdates([
            "AutomaticDownload": true, "ConfigDataInstall": true, "CriticalUpdateInstall": true,
            "AutomaticallyInstallMacOSUpdates": true,
        ]) == .on)
        #expect(SystemProtectionParser.securityUpdates(["CriticalUpdateInstall": false]) == .off)
        #expect(SystemProtectionParser.securityUpdates(["ConfigDataInstall": false, "CriticalUpdateInstall": true]) == .off)
        #expect(SystemProtectionParser.securityUpdates(["AutomaticCheckEnabled": false]) == .off)
        // A key that was never written means the default, which is on.
        #expect(SystemProtectionParser.securityUpdates([:]) == .on)
    }

    @Test func whatCannotBeCheckedIsUnknownNotOn() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        // No tools in the fixture and no preferences file.
        let all = await SystemProtectionReader(env: fx.env).read()
        #expect(all.map(\.kind) == [.gatekeeper, .systemIntegrity, .fileVault, .securityUpdates, .firewall])
        #expect(all.allSatisfy { $0.state == .unknown })
    }

    @Test func readsTheToolsAndThePreferences() async throws {
        var fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let tools = try fx.tool("spctl", script: "echo 'assessments enabled'")
        _ = try fx.tool("csrutil", script: "echo 'System Integrity Protection status: enabled.'")
        _ = try fx.tool("fdesetup", script: "echo 'FileVault is Off.'")
        try fx.write("/usr/libexec/ApplicationFirewall/socketfilterfw", "#!/bin/sh\necho 'Firewall is disabled. (State = 0)'\n")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: fx.url("/usr/libexec/ApplicationFirewall/socketfilterfw").path)
        try fx.writePlist("/Library/Preferences/com.apple.SoftwareUpdate.plist", ["CriticalUpdateInstall": true, "ConfigDataInstall": true])
        fx = try fx.with(tools: [tools])

        let all = await SystemProtectionReader(env: fx.env).read()
        #expect(all.map(\.state) == [.on, .on, .off, .on, .off])

        var report = ProtectionReport()
        report.protections = all
        #expect(report.protectionsOn == 3)
    }

    @Test func everyRowButSIPOpensAPane() {
        for kind in SystemProtection.Kind.allCases {
            let url = SystemProtection(kind, .off).settingsURL
            if kind == .systemIntegrity {
                #expect(url == nil)
            } else {
                #expect(url?.hasPrefix("x-apple.systempreferences:") == true)
            }
        }
    }
}

/// Collects values from closures that run on other threads.
final class Recorder<Value: Sendable>: Sendable {
    private let stored = Mutex<[Value]>([])

    func add(_ value: Value) {
        stored.withLock { $0.append(value) }
    }

    var values: [Value] {
        stored.withLock { $0 }
    }
}
