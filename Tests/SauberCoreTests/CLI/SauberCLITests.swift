import Foundation
import Testing
@testable import SauberCore

/// Runs the `sauber` command against a stand-in system and keeps what it printed, which
/// sections it scanned and which notices it would have posted.
private struct CLIHarness {
    let context: AppContext
    let out = MenuBarTestBox<String>()
    let err = MenuBarTestBox<String>()
    let scans = MenuBarTestBox<[SectionID]>()
    let notices = MenuBarTestBox<ScheduledNotice>()
    let updates = MenuBarTestBox<[String]>()
    /// What the stand-in scan reports. Nil runs the real scanners.
    var outcome: ScanOutcome?
    var updateStatus: Int32 = 0
    /// The stand-in system's running programs. Nil means they cannot be listed.
    var running: [String]? = []

    init(context: AppContext, outcome: ScanOutcome? = nil) {
        self.context = context
        self.outcome = outcome
    }

    @discardableResult
    func run(_ words: String...) async -> Int32 {
        let (out, err, scans, notices, updates) = (self.out, self.err, self.scans, self.notices, self.updates)
        let (outcome, updateStatus) = (self.outcome, self.updateStatus)
        let running = self.running
        let cli = SauberCLI(
            context: context,
            io: CLIIO(out: { out.add($0) }, err: { err.add($0) }),
            scan: { context, sections, progress in
                scans.add(sections)
                if let outcome { return outcome }
                return await SectionScan.run(context: context, sections: sections, progress: progress)
            },
            notify: { notices.add($0) },
            update: { arguments, _ in
                updates.add(arguments)
                return updateStatus
            },
            running: { _ in running })
        return await cli.run(words)
    }

    var printed: String { out.all.joined(separator: "\n") }
    var complaints: String { err.all.joined(separator: "\n") }
}

/// The scan result the mockups show, written out here so that these tests do not depend on
/// the words of any section's own sample data.
func mockupScanResult() -> ScanResult {
    func section(
        _ id: SectionID, found: Int64 = 0, safe: Int64 = 0, review: Int64 = 0, items: Int, _ headline: String,
        _ attention: Attention? = nil
    ) -> SectionSummary {
        SectionSummary(
            section: id, title: id.title,
            totals: SectionTotals(foundBytes: found, safeBytes: safe, reviewBytes: review, items: items),
            headline: headline, attention: attention)
    }
    return ScanResult(
        version: "1.4.2", date: Date(timeIntervalSince1970: 1_798_191_720), seconds: 38, volume: .demo,
        sections: [
            section(.systemJunk, found: 18_600_000_000, safe: 18_600_000_000, items: 2_163,
                    "Logs, app caches, browser caches, updater leftovers"),
            section(.developer, found: 267_800_000_000, safe: 164_700_000_000, review: 103_100_000_000, items: 961,
                    "Simulators, package caches, stale build folders"),
            section(.largeFiles, found: 22_400_000_000, review: 22_400_000_000, items: 41,
                    "41 files over 1 GB, unopened for a year or more"),
            section(.applications, found: 96_200_000_000, review: 6_200_000_000, items: 64,
                    "6 updates · 2 not opened in 6 months", Attention("6 updates")),
            section(.startup, items: 14, "14 items run without asking", Attention("2 new", tone: .amber)),
            section(.protection, items: 64, "No known malware in 64 apps", Attention("Clear", tone: .accent)),
        ])
}

private func demoResult() -> ScanResult { mockupScanResult() }

@Suite struct SauberCLITests {
    // MARK: - version, help, usage

    @Test func versionPrintsTheVersion() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let h = CLIHarness(context: fx.context)
        #expect(await h.run("version") == 0)
        #expect(h.out.all == ["sauber \(AppInfo.version)"])
        #expect(h.err.all.isEmpty)
        #expect(h.scans.all.isEmpty)
    }

    @Test func helpGoesToStandardOutput() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let h = CLIHarness(context: fx.context)
        #expect(await h.run() == 0)
        #expect(h.printed.contains(CLIParser.usage))
        #expect(await h.run("help", "clean") == 0)
        #expect(h.printed.contains("--dry-run"))
        #expect(h.err.all.isEmpty)
    }

    @Test func aWrongCommandLineEndsWithStatusTwoAndAUsageLineAndDoesNothing() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.file("Library/Caches/com.example.app/blob.bin")
        let h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "c", section: .systemJunk, title: "Example cache", paths: [cache], method: .delete),
        ]))

        #expect(await h.run("clean", "--yess") == CLIExit.usage.rawValue)
        #expect(h.err.all == ["sauber: unknown option \"--yess\"", "usage: sauber clean (--dry-run | --yes) [--json]"])
        #expect(h.out.all.isEmpty)
        #expect(h.scans.all.isEmpty)
        #expect(fx.exists("Library/Caches/com.example.app/blob.bin"))

        #expect(await h.run("clean", "--dry-run", "--yes") == CLIExit.usage.rawValue)
        #expect(await h.run("scan", "--quick") == CLIExit.usage.rawValue)
        #expect(await h.run("purge") == CLIExit.usage.rawValue)
        #expect(h.complaints.contains(CLIParser.usage))
        #expect(h.scans.all.isEmpty)
        #expect(fx.exists("Library/Caches/com.example.app/blob.bin"))
    }

    @Test func updateIsHandedItsArgumentsAndItsStatusComesBack() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        var h = CLIHarness(context: fx.context)
        h.updateStatus = 7
        #expect(await h.run("update", "--check", "--json") == 7)
        #expect(h.updates.all == [["--check", "--json"]])
        #expect(h.scans.all.isEmpty)
    }

    // MARK: - scan

    @Test func scanPrintsATableOfTotalsAndHeadlines() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: demoResult()))
        #expect(await h.run("scan") == 0)
        #expect(h.scans.all == [SectionScan.scanned])

        let lines = h.out.all
        #expect(lines.first == "Macintosh HD: 194.8 GB free of 994.7 GB")
        #expect(lines.contains("Section            Safe to clear  Worth a look"))
        #expect(lines.contains("System Junk              18.6 GB             –  Logs, app caches, browser caches, updater leftovers"))
        #expect(lines.contains("Developer               164.7 GB      103.1 GB  Simulators, package caches, stale build folders"))
        #expect(lines.contains("Large & Old Files              –       22.4 GB  41 files over 1 GB, unopened for a year or more"))
        // Sections that only check show no sizes: the apps' own size is not space to clear.
        // A flag that the headline already spells out is not repeated.
        #expect(lines.contains("Applications                   –             –  6 updates · 2 not opened in 6 months"))
        #expect(lines.contains("Startup Items                  –             –  14 items run without asking (2 new)"))
        #expect(lines.contains("Protection                     –             –  No known malware in 64 apps (Clear)"))
        #expect(lines.contains("183.3 GB is safe to clear, 125.5 GB is worth a look. Scanned in 38 s."))
        #expect(lines.last == "Run \"sauber clean --dry-run\" to see what would be removed.")
        #expect(h.err.all.isEmpty)
        // A plain scan saves nothing, logs nothing and tells nobody.
        #expect(ScheduledScanRecord.read(fx.context) == nil)
        #expect(await fx.context.log.entries().isEmpty)
        #expect(h.notices.all.isEmpty)
    }

    @Test func scanAsJSONIsNothingButTheResult() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let result = demoResult()
        let h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: result))
        #expect(await h.run("scan", "--json") == 0)
        #expect(h.out.all.count == 1)

        let data = Data(h.printed.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(ScanResult.self, from: data) == result)

        // The totals are in the JSON too, so a script need not add them up.
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["safeBytes"] as? Int == 183_300_000_000)
        #expect(object["reviewBytes"] as? Int == 125_500_000_000)
        #expect(object["version"] as? String == "1.4.2")
        let sections = try #require(object["sections"] as? [[String: Any]])
        #expect(sections.map { $0["section"] as? String } == ["systemJunk", "developer", "largeFiles", "applications", "startup", "protection"])
        #expect(sections[4]["headline"] as? String == "14 items run without asking")
    }

    @Test func theRealScannersRunSideBySideOnAnEmptyHome() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let outcome = await SectionScan.run(context: fx.context)
        #expect(outcome.result.sections.map(\.section) == SectionScan.scanned)
        #expect(outcome.result.sections.map(\.title) == SectionScan.scanned.map(\.title))
        // Nothing in an empty home is selected to be removed.
        #expect(outcome.cleanRequests.isEmpty)
        #expect(outcome.result.safeBytes == 0)

        let onlyTwo = await SectionScan.run(context: fx.context, sections: SectionScan.cleaned)
        #expect(onlyTwo.result.sections.map(\.section) == [.systemJunk, .developer])
        // Sections without a scanner of their own are left out, not invented.
        let none = await SectionScan.run(context: fx.context, sections: [.overview, .diskMap])
        #expect(none.result.sections.isEmpty)
    }

    @Test func inTheDemoTheScanIsTheMockups() async {
        let outcome = await SectionScan.run(context: .demo())
        #expect(outcome.result.safeBytes == 183_300_000_000)
        #expect(outcome.result.reviewBytes == 125_500_000_000)
        #expect(outcome.result.volume == .demo)
    }

    // MARK: - clean

    @Test func cleanWithoutAFlagExplainsAndRemovesNothing() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.file("Library/Caches/com.example.app/blob.bin")
        let h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "c", section: .systemJunk, title: "Example cache", paths: [cache], method: .delete),
        ]))
        #expect(await h.run("clean") == CLIExit.notConfirmed.rawValue)
        #expect(h.printed.contains("sauber clean --dry-run"))
        #expect(h.printed.contains("sauber clean --yes"))
        #expect(h.out.all.last == "Nothing has been removed.")
        // It does not even scan.
        #expect(h.scans.all.isEmpty)
        #expect(fx.exists("Library/Caches/com.example.app/blob.bin"))
    }

    @Test func aDryRunSaysWhatWouldGoAndChangesNothing() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.folder("Library/Caches/com.example.app")
        try fx.file("Library/Caches/com.example.app/a.bin", bytes: 300_000)
        try fx.file("Library/Caches/com.example.app/b.bin", bytes: 300_000)
        let h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "c", section: .systemJunk, title: "Example cache", paths: [cache], method: .deleteContents),
        ]))

        #expect(await h.run("clean", "--dry-run") == 0)
        // Clean only scans the two sections it cleans.
        #expect(h.scans.all == [[.systemJunk, .developer]])
        #expect(h.out.all.first == "Would remove (nothing has been changed):")
        #expect(h.printed.contains("System Junk  Example cache"))
        #expect(h.printed.contains("2 items"))
        #expect(h.printed.contains("Would free "))
        #expect(h.out.all.last == "Run \"sauber clean --yes\" to remove it.")
        #expect(fx.exists("Library/Caches/com.example.app/a.bin"))
        #expect(fx.exists("Library/Caches/com.example.app/b.bin"))
        // A dry run is not written to the log.
        #expect(await fx.context.log.entries().isEmpty)
    }

    @Test func cleanWithYesRemovesWhatTheScanSelectedAndOnlyThat() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.folder("Library/Caches/com.example.app")
        try fx.file("Library/Caches/com.example.app/a.bin", bytes: 300_000)
        try fx.file("Library/Caches/com.example.app/deep/b.bin", bytes: 300_000)
        let derived = try fx.file("Library/Developer/Xcode/DerivedData/App-abc/Build/out.o", bytes: 500_000)
        // Not selected by any request: must survive.
        try fx.file("Library/Caches/com.example.other/keep.bin")
        try fx.file("Documents/thesis.pages")

        let h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "c", section: .systemJunk, title: "Example cache", paths: [cache], method: .deleteContents),
            CleanRequest(id: "d", section: .developer, title: "DerivedData",
                         paths: [derived.deletingLastPathComponent().deletingLastPathComponent()], method: .delete),
        ]))

        #expect(await h.run("clean", "--yes") == 0)
        #expect(h.out.all.first == "Removed:")
        #expect(h.printed.contains("Developer    DerivedData"))
        #expect(h.out.all.last?.hasPrefix("Freed ") == true)
        #expect(h.err.all.isEmpty)

        #expect(FSScan.isFolder(cache))
        #expect(FSScan.children(cache).isEmpty)
        #expect(!fx.exists("Library/Developer/Xcode/DerivedData/App-abc"))
        #expect(fx.exists("Library/Developer/Xcode/DerivedData"))
        #expect(fx.exists("Library/Caches/com.example.other/keep.bin"))
        #expect(fx.exists("Documents/thesis.pages"))

        // The log names the clean and every path that went.
        let entry = try #require(await fx.context.log.entries().first)
        #expect(entry.kind == .clean)
        #expect(entry.title == "Clean from the command line")
        #expect(entry.details.contains { $0.path.hasSuffix("/Library/Developer/Xcode/DerivedData/App-abc") })
        #expect(entry.details.count == 3)
    }

    @Test func whatTheEngineRefusesIsLeftAloneAndTheStatusSaysSo() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let keychain = try fx.file("Library/Keychains/login.keychain-db")
        let cache = try fx.file("Library/Caches/com.example.app/a.bin")
        let h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "k", section: .systemJunk, title: "Not a cache", paths: [keychain], method: .delete),
            CleanRequest(id: "c", section: .systemJunk, title: "Example cache", paths: [cache], method: .delete),
        ]))

        #expect(await h.run("clean", "--yes") == CLIExit.failed.rawValue)
        #expect(fx.exists("Library/Keychains/login.keychain-db"))
        // The rest of the clean still happens.
        #expect(!fx.exists("Library/Caches/com.example.app/a.bin"))
        #expect(h.complaints.contains("sauber: could not remove Not a cache:"))
        #expect(h.complaints.contains("is protected and is never removed"))
        #expect(h.printed.contains("could not be removed"))
    }

    @Test func whatBelongsToAnOpenAppIsSkipped() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let derived = try fx.folder("Library/Developer/Xcode/DerivedData/App-abc")
        try fx.file("Library/Developer/Xcode/DerivedData/App-abc/out.o")
        let context = AppContext.fixture(home: fx.home, root: fx.root, running: ["com.apple.dt.Xcode"])
        let h = CLIHarness(context: context, outcome: ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "d", section: .developer, title: "DerivedData", paths: [derived], method: .delete,
                         requiresClosedApps: ["com.apple.dt.Xcode"]),
        ]))
        #expect(await h.run("clean", "--yes") == 0)
        #expect(h.printed.contains("skipped: Xcode is open"))
        #expect(fx.exists("Library/Developer/Xcode/DerivedData/App-abc/out.o"))
    }

    @Test func whatARunningProgramUsesIsSkipped() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let used = try fx.file("Library/Caches/com.example.used/a.bin")
        let idle = try fx.file("Library/Caches/com.example.idle/a.bin")
        var h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "u", section: .developer, title: "Used", paths: [used], method: .delete),
            CleanRequest(id: "i", section: .developer, title: "Idle", paths: [idle], method: .delete),
        ]))
        h.running = ["/usr/local/bin/server --cache \(used.path)"]
        #expect(await h.run("clean", "--yes") == 0)
        #expect(h.printed.contains("skipped: a running program is using it"))
        #expect(fx.exists("Library/Caches/com.example.used/a.bin"))
        #expect(!fx.exists("Library/Caches/com.example.idle/a.bin"))
    }

    @Test func aCleanThatIsStoppedDuringTheScanRemovesNothing() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.file("Library/Caches/com.example.app/a.bin")
        let outcome = ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "c", section: .systemJunk, title: "Example cache", paths: [cache], method: .delete),
        ])
        let context = fx.context
        for words in [["clean", "--yes"], ["scan", "--scheduled"]] {
            context.settings.update { $0.afterScheduledScan = .cleanSafe }
            let cli = SauberCLI(
                context: context, io: CLIIO(out: { _ in }, err: { _ in }),
                scan: { _, _, _ in
                    // Stopped while it scans, as Control-C does.
                    withUnsafeCurrentTask { $0?.cancel() }
                    return outcome
                }, notify: { _ in })
            #expect(await Task { await cli.run(words) }.value == CLIExit.interrupted.rawValue)
        }
        #expect(fx.exists("Library/Caches/com.example.app/a.bin"))
        #expect(ScheduledScanRecord.read(context) == nil)
        #expect(await context.log.entries().isEmpty)
    }

    @Test func cleanAsJSONIsTheSummary() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.file("Library/Caches/com.example.app/a.bin", bytes: 300_000)
        let h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "c", section: .systemJunk, title: "Example cache", paths: [cache], method: .delete),
        ]))
        #expect(await h.run("clean", "--dry-run", "--json") == 0)
        #expect(h.out.all.count == 1)
        let summary = try JSONDecoder().decode(CleanSummary.self, from: Data(h.printed.utf8))
        #expect(summary.dryRun)
        #expect(summary.freedBytes >= 300_000)
        #expect(summary.outcomes.map(\.title) == ["Example cache"])
        #expect(fx.exists("Library/Caches/com.example.app/a.bin"))
    }

    @Test func nothingSelectedIsNotAnError() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: demoResult()))
        #expect(await h.run("clean", "--yes") == 0)
        #expect(h.out.all == ["Nothing is selected to clean."])
        #expect(await h.run("clean", "--dry-run") == 0)
        #expect(h.out.all.last == "Nothing is selected to clean. Nothing has been changed.")
    }

    // MARK: - scan --scheduled

    @Test func aScheduledScanSavesLogsAndTellsTheUser() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.file("Library/Caches/com.example.app/a.bin")
        let context = fx.context
        let h = CLIHarness(context: context, outcome: ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "c", section: .systemJunk, title: "Example cache", paths: [cache], method: .delete),
        ]))

        #expect(await h.run("scan", "--scheduled") == 0)

        // Saved under the state folder.
        let file = ScheduledScanRecord.file(context)
        #expect(file.path.hasPrefix(context.paths.state.path + "/"))
        let record = try #require(ScheduledScanRecord.read(context))
        #expect(record.result == demoResult())
        #expect(record.cleaned == nil)

        // In the log.
        let entries = await context.log.entries()
        #expect(entries.count == 1)
        #expect(entries.first?.kind == .scan)
        #expect(entries.first?.title == "Scheduled scan")
        #expect(entries.first?.result == "183.3 GB safe to clear")

        // The user is told once, and the saved record has what they were told.
        #expect(h.notices.all == [ScheduledNotice(title: "183.3 GB is safe to clear", body: "Startup Items: 2 new.")])
        #expect(record.notice == h.notices.all.first)

        // The default is to report only: nothing was removed.
        #expect(context.settings.value.afterScheduledScan == .reportOnly)
        #expect(fx.exists("Library/Caches/com.example.app/a.bin"))
    }

    @Test func aScheduledScanCleansOnlyWhenSettingsSaySo() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.file("Library/Caches/com.example.app/a.bin", bytes: 400_000)
        try fx.file("Documents/thesis.pages")
        let context = fx.context
        context.settings.update { $0.afterScheduledScan = .cleanSafe }
        let h = CLIHarness(context: context, outcome: ScanOutcome(result: demoResult(), cleanRequests: [
            CleanRequest(id: "c", section: .systemJunk, title: "Example cache", paths: [cache], method: .delete),
        ]))

        #expect(await h.run("scan", "--scheduled", "--json") == 0)
        #expect(!fx.exists("Library/Caches/com.example.app/a.bin"))
        #expect(fx.exists("Documents/thesis.pages"))

        let record = try #require(ScheduledScanRecord.read(context))
        let cleaned = try #require(record.cleaned)
        #expect(!cleaned.dryRun)
        #expect(cleaned.freedBytes >= 400_000)
        #expect(h.notices.all.count == 1)
        #expect(h.notices.all.first?.title.hasPrefix("Sauber cleared ") == true)

        // With --json the one thing printed is the saved record.
        #expect(h.out.all.count == 1)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let printed = try decoder.decode(ScheduledScanRecord.self, from: Data(h.printed.utf8))
        #expect(printed.cleaned?.freedBytes == cleaned.freedBytes)

        // The clean and the scan are both in the log.
        let titles = await context.log.entries().map(\.title)
        #expect(Set(titles) == ["Scheduled clean", "Scheduled scan"])
    }

    @Test func aScheduledScanWithNothingToSayStaysQuiet() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        var quiet = demoResult()
        quiet.sections = [SectionSummary(section: .systemJunk, title: "System Junk", totals: .zero, headline: "")]
        let h = CLIHarness(context: fx.context, outcome: ScanOutcome(result: quiet))
        #expect(await h.run("scan", "--scheduled") == 0)
        #expect(h.notices.all.isEmpty)
        // The scan is still saved and logged. Only the notification is left out.
        let record = try #require(ScheduledScanRecord.read(fx.context))
        #expect(record.notice == nil)
        #expect(await fx.context.log.entries().map(\.title) == ["Scheduled scan"])
        #expect(h.printed.contains("Nothing to clear."))
    }

    @Test func inTheDemoAScheduledScanTouchesNothing() async {
        let context = AppContext.demo()
        context.settings.update { $0.afterScheduledScan = .cleanSafe }
        let h = CLIHarness(context: context)
        #expect(await h.run("scan", "--scheduled") == 0)
        #expect(h.notices.all.isEmpty)
        #expect(await context.log.entries().isEmpty)
        #expect(ScheduledScanRecord.read(context) == nil)
        #expect(!FileManager.default.fileExists(atPath: ScheduledScanRecord.file(context).path))
        #expect(h.printed.contains("183.3 GB is safe to clear"))
    }

    @Test func aNotificationCentreThatNeverAnswersDoesNotHoldTheScanUp() async {
        // Asked for the first time, Notification Centre waits for the user. Nobody is there
        // when the weekly scan runs.
        let started = Date()
        let stuck = await UserNotifier.answer(within: .milliseconds(150), otherwise: false) {
            try? await Task.sleep(for: .seconds(30))
            return true
        }
        #expect(stuck == false)
        #expect(Date().timeIntervalSince(started) < 10)

        // An answer that comes in time is the answer.
        let quick = await UserNotifier.answer(within: .seconds(30), otherwise: false) { true }
        #expect(quick == true)
    }

    @Test func theTimeAScanTookIsWrittenToTheMillisecond() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let seconds = await SectionScan.run(context: fx.context).result.seconds
        #expect(seconds >= 0)
        #expect(abs(seconds * 1000 - (seconds * 1000).rounded()) < 1e-6)
    }

    @Test func notificationsAreNeverPostedFromAStandInSystem() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let notice = ScheduledNotice(title: "Test", body: "This must never appear.")
        #expect(await UserNotifier.post(notice, env: fx.context.env) == .notPosted("not the real system"))
        #expect(await UserNotifier.post(notice, env: .demo()) == .notPosted("the demo posts nothing"))
        // A title that starts with "-" must not be read as one of osascript's options.
        #expect(UserNotifier.scriptArguments(notice).suffix(3) == ["--", "Test", "This must never appear."])
        // The script takes the texts as arguments and holds no text of its own.
        #expect(UserNotifier.script.allSatisfy { !$0.contains("Test") && !$0.contains("\"") })
    }
}
