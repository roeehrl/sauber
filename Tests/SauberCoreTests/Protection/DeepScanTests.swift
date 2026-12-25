import Foundation
import Testing
@testable import SauberCore

@Suite struct DeepScanTests {
    @Test func readsClamscanLines() {
        #expect(ClamAV.parse(line: "/Users/someone/Downloads/eicar.com: Win.Test.EICAR_HDB-1 FOUND")
            == .finding(DeepScanFinding(path: "/Users/someone/Downloads/eicar.com", signature: "Win.Test.EICAR_HDB-1")))
        // A colon and a space inside the path do not confuse it.
        #expect(ClamAV.parse(line: "/Users/someone/Notes: drafts/a.zip: Osx.Trojan.Generic-1 FOUND")
            == .finding(DeepScanFinding(path: "/Users/someone/Notes: drafts/a.zip", signature: "Osx.Trojan.Generic-1")))
        #expect(ClamAV.parse(line: "/Users/someone/Library/Mail: Permission denied ERROR") == .unreadable)
        #expect(ClamAV.parse(line: "LibClamAV Error: cli_loaddbdir: No supported database files found in /opt/homebrew/var/lib/clamav")
            == .complaint("cli_loaddbdir: No supported database files found in /opt/homebrew/var/lib/clamav"))
        #expect(ClamAV.parse(line: "ERROR: No supported database files found") == .error("No supported database files found"))
        #expect(ClamAV.parse(line: "WARNING: Can't open file /Users/someone/a.txt: Permission denied") == .unreadable)
        #expect(ClamAV.parse(line: "/Users/someone/private: Can't open directory.") == .unreadable)
        #expect(ClamAV.parse(line: "/Users/someone/Downloads/report.pdf: OK") == .other)
        #expect(ClamAV.parse(line: "") == .other)
        // Without a path in front it is not a finding.
        #expect(ClamAV.parse(line: "Something FOUND") == .other)
    }

    @Test func runsClamscanAsTheScreenSays() {
        let args = ClamAV.arguments(
            folders: [URL(fileURLWithPath: "/Users/someone/Downloads"), URL(fileURLWithPath: "/Applications")],
            exclusions: [URL(fileURLWithPath: "/Users/someone/Downloads/big.d")])
        #expect(Array(args.prefix(3)) == ["-r", "--infected", "--no-summary"])
        #expect(Array(args.suffix(2)) == ["/Users/someone/Downloads", "/Applications"])
        #expect(args.contains(#"--exclude-dir=^/Users/someone/Downloads/big\.d(/|$)"#))
        #expect(args.contains(#"--exclude=^/Users/someone/Downloads/big\.d$"#))
        #expect(ClamAV.escaped("/a (1)/c++") == #"/a \(1\)/c\+\+"#)
        // Nothing in the arguments removes or moves a file.
        #expect(!args.contains { $0.hasPrefix("--remove") || $0.hasPrefix("--move") || $0.hasPrefix("--copy") })
    }

    @Test func describesTheLastRunAsTheMockupDoes() throws {
        let cal = Calendar.current
        let now = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10)))
        let finished = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 9)))
        let last = DeepScanResult(finished: finished, folders: ["~/Downloads"], filesScanned: 412_880, seconds: 660)
        let status = DeepScanStatus.describe(installed: true, signaturesUpdated: now.addingTimeInterval(-3600), last: last, now: now)
        #expect(status.summary == "Reads every file in the places you pick, using open-source signatures updated today. Last run on 23 Dec: 412,880 files in 11 minutes, nothing found.")
        #expect(status.summary == ProtectionReport.demo().deepScan.summary)
        #expect(!status.signaturesAreStale(now: now))
    }

    @Test func describesTheOtherStates() {
        let now = Date()
        let missing = DeepScanStatus.describe(installed: false, signaturesUpdated: nil, last: nil, now: now)
        #expect(missing.summary.hasPrefix("ClamAV is not installed."))
        #expect(missing.summary.contains("Sauber does not install it"))
        #expect(DeepScanStatus.installCommand == "brew install clamav")
        #expect(!missing.signaturesAreStale(now: now))

        let fresh = DeepScanStatus.describe(installed: true, signaturesUpdated: nil, last: nil, now: now)
        #expect(fresh.summary.contains("no signatures yet"))
        #expect(fresh.summary.hasSuffix("Not run yet."))
        #expect(fresh.signaturesAreStale(now: now))

        let old = DeepScanStatus.describe(installed: true, signaturesUpdated: now.addingTimeInterval(-5 * 86_400), last: nil, now: now)
        #expect(old.summary.contains("updated 5 days ago"))
        #expect(old.signaturesAreStale(now: now))

        let found = DeepScanResult(
            finished: now, folders: [], filesScanned: 1200, seconds: 95,
            findings: [DeepScanFinding(path: "/a", signature: "X"), DeepScanFinding(path: "/b", signature: "Y")], unreadable: 3)
        let withFindings = DeepScanStatus.describe(installed: true, signaturesUpdated: now, last: found, now: now)
        #expect(withFindings.summary.hasSuffix("Last run today: 1,200 files in 2 minutes, 2 findings. 3 files could not be read."))

        let stopped = DeepScanResult(finished: now, folders: [], filesScanned: 10, seconds: 40, stopped: true)
        #expect(DeepScanStatus.describe(installed: true, signaturesUpdated: now, last: stopped, now: now).summary
            .hasSuffix("Last run today: stopped after 40 seconds, nothing found so far."))

        // A run that failed must not read as "nothing found".
        let failed = DeepScanResult(finished: now, folders: [], failure: "ClamAV stopped: no signatures.")
        let text = DeepScanStatus.describe(installed: true, signaturesUpdated: now, last: failed, now: now).summary
        #expect(text.contains("did not finish"))
        #expect(!text.contains("nothing found"))
    }

    @Test func saysSoWhenClamAVIsNotInstalled() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try fx.write("~/Downloads/a.txt")
        fx.context.settings.update { $0.deepScanFolders = ["~/Downloads"] }
        let clam = ClamAV(context: fx.context)
        #expect(clam.scanner == nil)
        #expect(!clam.status().installed)
        let result = await clam.scan()
        #expect(result.failure == "ClamAV is not installed.")
        #expect(result.findings.isEmpty)
    }

    /// A stand-in `clamscan` that flags one file, the way the real one prints it.
    @Test func streamsFindingsKeepsTheResultAndDeletesNothing() async throws {
        let plain = try ProtectionFixture()
        defer { plain.cleanUp() }
        let tools = try plain.tool("clamscan", script: """
        for last in "$@"; do :; done
        echo "$last/eicar.com: Win.Test.EICAR_HDB-1 FOUND"
        echo "$last/locked.bin: Permission denied ERROR"
        exit 1
        """)
        let fx = try plain.with(tools: [tools])
        try fx.write("~/Downloads/eicar.com")
        try fx.write("~/Downloads/locked.bin")
        try fx.write("~/Downloads/sub/notes.txt")
        try fx.write("~/Downloads/skipped/big.iso")
        fx.context.settings.update {
            $0.deepScanFolders = ["~/Downloads", "~/NoSuchFolder"]
            $0.exclusions = ["~/Downloads/skipped"]
        }

        let clam = ClamAV(context: fx.context)
        #expect(clam.status().installed)
        #expect(clam.status().last == nil)

        let seen = ValueLog<DeepScanProgress>()
        let result = await clam.scan { seen.add($0) }
        let flagged = fx.url("~/Downloads/eicar.com").path
        #expect(result.failure == nil)
        #expect(!result.stopped)
        #expect(result.findings == [DeepScanFinding(path: flagged, signature: "Win.Test.EICAR_HDB-1")])
        #expect(result.unreadable == 1)
        // Three files in the place that exists; the excluded folder is not counted.
        #expect(result.filesScanned == 3)
        #expect(seen.values.contains { $0.findings.count == 1 })

        // Sauber lists what ClamAV flags. It removes nothing.
        #expect(fx.exists("~/Downloads/eicar.com"))
        // The result is remembered for the next time the screen opens.
        #expect(fx.exists("~/Library/Application Support/Sauber/state/protection-deepscan.json"))
        let status = ClamAV(context: fx.context).status()
        #expect(status.last?.findings == result.findings)
        #expect(status.summary.contains("1 finding"))
        // The activity log has the scan.
        let entries = await fx.context.log.entries()
        #expect(entries.first?.kind == .protection)
        #expect(entries.first?.title == "Deep scan")
    }

    @Test func aScanThatCannotStartIsAFailureNotAllClear() async throws {
        let plain = try ProtectionFixture()
        defer { plain.cleanUp() }
        let tools = try plain.tool("clamscan", script: """
        echo "LibClamAV Error: cli_loaddbdir: No supported database files found in /opt/homebrew/var/lib/clamav" >&2
        echo "ERROR: Can't open file or directory" >&2
        exit 2
        """)
        let fx = try plain.with(tools: [tools])
        try fx.write("~/Downloads/a.txt")
        fx.context.settings.update { $0.deepScanFolders = ["~/Downloads"] }

        let result = await ClamAV(context: fx.context).scan()
        #expect(result.findings.isEmpty)
        #expect(result.failure?.hasPrefix("ClamAV stopped:") == true)
        let status = ClamAV(context: fx.context).status()
        #expect(status.summary.contains("did not finish"))
    }

    /// One file it may not open makes clamscan end with 2, and `--infected` hides which.
    @Test func filesItMayNotOpenAreNotAFailedScan() async throws {
        let plain = try ProtectionFixture()
        defer { plain.cleanUp() }
        let tools = try plain.tool("clamscan", script: "exit 2")
        let fx = try plain.with(tools: [tools])
        try fx.write("~/Downloads/a.txt")
        fx.context.settings.update { $0.deepScanFolders = ["~/Downloads"] }

        let result = await ClamAV(context: fx.context).scan()
        #expect(result.failure == nil)
        #expect(result.hadErrors)
        #expect(ClamAV(context: fx.context).status().summary.hasSuffix("nothing found. Some files could not be read."))
    }

    /// A scanner that is killed half-way has not cleared anything.
    @Test func aScanThatIsCutShortIsAFailure() async throws {
        let plain = try ProtectionFixture()
        defer { plain.cleanUp() }
        // SIGHUP is signal 1, which must not be read as ClamAV's status 1.
        let tools = try plain.tool("clamscan", script: "echo \"/x: Permission denied ERROR\"; kill -HUP $$; sleep 5")
        let fx = try plain.with(tools: [tools])
        try fx.write("~/Downloads/a.txt")
        fx.context.settings.update { $0.deepScanFolders = ["~/Downloads"] }
        let result = await ClamAV(context: fx.context).scan()
        #expect(result.failure == "ClamAV ended with status 129.")
    }

    @Test func findingsStayUntilTheFileIsGoneOrAFullScanClearsIt() async throws {
        let plain = try ProtectionFixture()
        defer { plain.cleanUp() }
        let tools = try plain.tool("clamscan", script: """
        for last in "$@"; do :; done
        echo "$last/bad.bin: Test.Sig-1 FOUND"
        exit 1
        """)
        let fx = try plain.with(tools: [tools])
        let bad = try fx.write("~/Downloads/bad.bin")
        fx.context.settings.update { $0.deepScanFolders = ["~/Downloads"] }
        let clam = ClamAV(context: fx.context)
        #expect(await clam.scan().findings.count == 1)

        // The next run fails before it reads anything. The file is still flagged.
        _ = try fx.tool("clamscan", script: "echo 'ERROR: no memory'; exit 2")
        let failed = await clam.scan()
        #expect(failed.failure != nil)
        #expect(failed.findings.map(\.path) == [bad.path])
        #expect(clam.status().last?.findings.count == 1)

        // The user removes the file: it is no longer listed.
        try FileManager.default.removeItem(at: bad)
        #expect(clam.status().last?.findings.isEmpty == true)
        #expect(clam.status().summary.hasSuffix("Nothing it flagged is there any more."))
    }

    @Test func stopsWhenCancelled() async throws {
        let plain = try ProtectionFixture()
        defer { plain.cleanUp() }
        let tools = try plain.tool("clamscan", script: "exec sleep 60")
        let fx = try plain.with(tools: [tools])
        try fx.write("~/Downloads/a.txt")
        fx.context.settings.update { $0.deepScanFolders = ["~/Downloads"] }

        let started = Date()
        let task = Task { await ClamAV(context: fx.context).scan() }
        try await Task.sleep(for: .milliseconds(400))
        task.cancel()
        let result = await task.value
        #expect(result.stopped)
        #expect(Date().timeIntervalSince(started) < 20)
    }

    @Test func findsTheSignaturesBesideTheTool() throws {
        let plain = try ProtectionFixture()
        defer { plain.cleanUp() }
        // Laid out as Homebrew does: <prefix>/bin/clamscan and <prefix>/var/lib/clamav.
        let bin = plain.base.appendingPathComponent("brew/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let tool = bin.appendingPathComponent("clamscan")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let fx = try plain.with(tools: [bin])
        #expect(ClamAV(context: fx.context).signaturesUpdated() == nil)

        let database = plain.base.appendingPathComponent("brew/var/lib/clamav")
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: true)
        try Data("signatures".utf8).write(to: database.appendingPathComponent("daily.cld"))
        try Data("not a database".utf8).write(to: database.appendingPathComponent("freshclam.dat"))
        let updated = try #require(ClamAV(context: fx.context).signaturesUpdated())
        #expect(abs(updated.timeIntervalSinceNow) < 60)
    }

    @Test func theDemoStartsNothing() async {
        let clam = ClamAV(context: .demo())
        #expect(clam.scanner == nil)
        #expect(clam.updater == nil)
        let result = await clam.scan()
        #expect(result.failure != nil)
        let update = await clam.updateSignatures()
        #expect(!update.ok)
    }

    @Test func updatingReportsWhatFreshclamSays() async throws {
        let plain = try ProtectionFixture()
        defer { plain.cleanUp() }
        let tools = try plain.tool("freshclam", script: """
        echo "ERROR: Can't open/parse the config file /opt/homebrew/etc/clamav/freshclam.conf"
        exit 2
        """)
        let fx = try plain.with(tools: [tools])
        let update = await ClamAV(context: fx.context).updateSignatures()
        #expect(!update.ok)
        #expect(update.message.contains("freshclam.conf.sample"))

        let missing = await ClamAV(context: plain.context).updateSignatures()
        #expect(missing == SignatureUpdate(ok: false, message: "freshclam is not installed."))
    }
}
