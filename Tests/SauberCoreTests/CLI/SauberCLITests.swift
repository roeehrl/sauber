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
        // The command as it is shipped, for the scan it does when it is given no other.
        let shipped = SauberCLI(context: context, running: { _ in running })
        let cli = SauberCLI(
            context: context,
            io: CLIIO(out: { out.add($0) }, err: { err.add($0) }),
            scan: { context, sections, scheduled, progress in
                scans.add(sections)
                if let outcome { return outcome }
                return await shipped.scan(context, sections, scheduled, progress)
            },
            notify: { notices.add($0) },
            update: { arguments, _ in
                updates.add(arguments)
                return updateStatus
            })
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

/// The mockup's result with a clean of the test's own making, run by the real engine.
private func outcome(_ context: AppContext, _ requests: [CleanRequest]) -> ScanOutcome {
    ScanOutcome(result: demoResult(), cleaners: [SectionCleaner { dryRun, logTitle in
        await context.engine.run(requests, dryRun: dryRun, logTitle: logTitle)
    }])
}

/// Writes a file that was last changed three weeks ago, as the folders around it were, and
/// is big enough for its folder to get a line of its own.
@discardableResult
private func oldFile(_ fx: MenuBarTestHome, _ path: String) throws -> URL {
    let file = try fx.file(path, bytes: 12_000_000)
    var place = file
    while place.path != fx.home.path {
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-21 * 86_400)], ofItemAtPath: place.path)
        place.deleteLastPathComponent()
    }
    return file
}

private let junkFile = "Library/Caches/com.example.app/data.bin"
private let buildFile = "Library/Developer/Xcode/DerivedData/App-abc/Build/x.o"

/// Something for both sections that `sauber clean` cleans, and something that is not junk.
private func fillWithJunk(_ fx: MenuBarTestHome) throws {
    try oldFile(fx, junkFile)
    try oldFile(fx, buildFile)
    try oldFile(fx, "Documents/thesis.pages")
}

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
        let h = CLIHarness(context: fx.context, outcome: outcome(fx.context, [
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
        #expect(!outcome.hasSomethingToClean)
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
        let h = CLIHarness(context: fx.context, outcome: outcome(fx.context, [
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

    // These three run the scanners and the cleaners the shipped command runs.

    @Test func aDryRunSaysWhatWouldGoAndChangesNothing() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        try fillWithJunk(fx)
        let h = CLIHarness(context: fx.context)

        #expect(await h.run("clean", "--dry-run") == 0)
        // Clean only scans the two sections it cleans.
        #expect(h.scans.all == [[.systemJunk, .developer]])
        #expect(h.out.all.first == "Would remove (nothing has been changed):")
        #expect(h.printed.contains("System Junk  "))
        #expect(h.printed.contains("Developer    "))
        #expect(h.printed.contains("Would free 24 MB in 2 items."))
        #expect(h.out.all.last == "Run \"sauber clean --yes\" to remove it.")
        #expect(fx.exists(junkFile))
        #expect(fx.exists(buildFile))
        // A dry run is not written to the log.
        #expect(await fx.context.log.entries().isEmpty)
    }

    @Test func cleanWithYesRemovesWhatTheScanSelectedAndOnlyThat() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        try fillWithJunk(fx)
        let h = CLIHarness(context: fx.context)

        #expect(await h.run("clean", "--yes") == 0)
        #expect(h.out.all.first == "Removed:")
        #expect(h.out.all.last?.hasPrefix("Freed 24 MB, 2 items, ") == true)
        #expect(h.err.all.isEmpty)

        #expect(!fx.exists(junkFile))
        #expect(!fx.exists("Library/Developer/Xcode/DerivedData/App-abc"))
        #expect(fx.exists("Library/Developer/Xcode/DerivedData"))
        #expect(fx.exists("Documents/thesis.pages"))

        // The log names every path that went, and says that it was not the app that did it.
        let entries = await fx.context.log.entries()
        #expect(entries.map(\.title) == ["Clean from the command line", "Clean from the command line"])
        #expect(entries.allSatisfy { $0.kind == .clean })
        let paths = entries.flatMap(\.details).map(\.path)
        #expect(paths.contains { $0.hasSuffix("/Library/Developer/Xcode/DerivedData/App-abc") })
        #expect(paths.contains { $0.contains("/Library/Caches/com.example.app") })
    }

    @Test func whatARunningProgramUsesIsSkipped() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        try fillWithJunk(fx)
        let idle = try oldFile(fx, "Library/Caches/com.example.idle/data.bin")
        var h = CLIHarness(context: fx.context)
        h.running = [
            "/usr/local/bin/server --cache \(fx.url("Library/Caches/com.example.app").path)",
            "/usr/bin/tool \(fx.url(buildFile).path)",
        ]
        #expect(await h.run("clean", "--yes") == 0)
        #expect(h.printed.contains("skipped: "))
        #expect(fx.exists(junkFile))
        #expect(fx.exists(buildFile))
        #expect(!FSScan.exists(idle))
    }

    @Test func whenTheProgramsCannotBeListedNothingIsRemoved() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        try fillWithJunk(fx)
        var h = CLIHarness(context: fx.context)
        h.running = nil
        #expect(await h.run("clean", "--yes") == 0)
        #expect(fx.exists(junkFile))
        #expect(fx.exists(buildFile))
    }

    /// The same home folder with a helper that has 5 GB of system junk to clear.
    private func context(_ fx: MenuBarTestHome, helper: MaintenanceFakeHelper) -> AppContext {
        AppContext(
            env: fx.context.env, paths: fx.context.paths, settings: SettingsStore(file: nil),
            log: ActivityLog(directory: nil), journal: TrashJournal(file: nil), helper: helper,
            moveToTrash: CleanEngine.fixtureTrash(home: fx.home))
    }

    @Test func theHelperOnlyMeasuresInADryRun() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let helper = MaintenanceFakeHelper { _ in HelperReply(ok: true, output: "5000000000\t/Library/Logs", bytes: 5_000_000_000) }
        let context = context(fx, helper: helper)

        #expect(await CLIHarness(context: context).run("clean", "--dry-run") == 0)
        #expect(await helper.asked == [.measureSystemJunk])
        #expect(await CLIHarness(context: context).run("clean", "--yes") == 0)
        #expect(await helper.asked.filter { $0 == .cleanSystemJunk }.count == 1)
    }

    @Test func whatTheEngineRefusesIsLeftAloneAndTheStatusSaysSo() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let keychain = try fx.file("Library/Keychains/login.keychain-db")
        let cache = try fx.file("Library/Caches/com.example.app/a.bin")
        let h = CLIHarness(context: fx.context, outcome: outcome(fx.context, [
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
        let h = CLIHarness(context: context, outcome: outcome(context, [
            CleanRequest(id: "d", section: .developer, title: "DerivedData", paths: [derived], method: .delete,
                         requiresClosedApps: ["com.apple.dt.Xcode"]),
        ]))
        #expect(await h.run("clean", "--yes") == 0)
        #expect(h.printed.contains("skipped: Xcode is open"))
        #expect(fx.exists("Library/Developer/Xcode/DerivedData/App-abc/out.o"))
    }

    @Test func aCleanThatIsStoppedDuringTheScanRemovesNothing() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let cache = try fx.file("Library/Caches/com.example.app/a.bin")
        let found = outcome(fx.context, [
            CleanRequest(id: "c", section: .systemJunk, title: "Example cache", paths: [cache], method: .delete),
        ])
        let context = fx.context
        for words in [["clean", "--yes"], ["scan", "--scheduled"]] {
            context.settings.update { $0.afterScheduledScan = .cleanSafe }
            let cli = SauberCLI(
                context: context, io: CLIIO(out: { _ in }, err: { _ in }),
                scan: { _, _, _, _ in
                    // Stopped while it scans, as Control-C does.
                    withUnsafeCurrentTask { $0?.cancel() }
                    return found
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
        let h = CLIHarness(context: fx.context, outcome: outcome(fx.context, [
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
        let h = CLIHarness(context: context, outcome: outcome(fx.context, [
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
        try fillWithJunk(fx)
        let context = fx.context
        context.settings.update { $0.afterScheduledScan = .cleanSafe }
        let h = CLIHarness(context: context)

        #expect(await h.run("scan", "--scheduled", "--json") == 0)
        #expect(!fx.exists(junkFile))
        #expect(!fx.exists(buildFile))
        #expect(fx.exists("Documents/thesis.pages"))

        let record = try #require(ScheduledScanRecord.read(context))
        let cleaned = try #require(record.cleaned)
        #expect(!cleaned.dryRun)
        #expect(cleaned.freedBytes >= 24_000_000)
        #expect(h.notices.all.count == 1)
        #expect(h.notices.all.first?.title.hasPrefix("Sauber cleared ") == true)

        // With --json the one thing printed is the saved record.
        #expect(h.out.all.count == 1)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let printed = try decoder.decode(ScheduledScanRecord.self, from: Data(h.printed.utf8))
        #expect(printed.cleaned?.freedBytes == cleaned.freedBytes)

        // The clean of each section and the scan are in the log, as the schedule's work.
        let titles = await context.log.entries().map(\.title)
        #expect(titles.sorted() == ["Scheduled clean", "Scheduled clean", "Scheduled scan"])
    }

    @Test func aScheduledScanLeavesNewStartupItemsNewForTheUser() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        func agent(_ label: String) throws {
            let file = try fx.folder("Library/LaunchAgents").appendingPathComponent(label + ".plist")
            try PropertyListSerialization.data(
                fromPropertyList: ["Label": label, "ProgramArguments": ["/bin/true"]], format: .xml, options: 0).write(to: file)
        }
        let memory = StartupMemory.file(in: fx.context.paths)
        let newcomer = StartupItem.makeID(.launchAgent, "local.newcomer")
        try agent("local.known")
        let h = CLIHarness(context: fx.context)
        #expect(await h.run("scan") == 0)
        let before = try #require(StartupMemory.load(memory))
        try agent("local.newcomer")

        #expect(await h.run("scan", "--scheduled") == 0)
        #expect(StartupMemory.load(memory) == before)
        // A scan that the user looks at does take note of it.
        #expect(await h.run("scan") == 0)
        #expect(StartupMemory.load(memory)?.firstSeen[newcomer] != nil)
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

    @Test(.timeLimit(.minutes(5))) func aNotificationCentreThatNeverAnswersDoesNotHoldTheScanUp() async {
        // Asked for the first time, Notification Centre waits for the user. Nobody is there
        // when the weekly scan runs.
        let stuck = await UserNotifier.answer(within: .milliseconds(150), otherwise: false) {
            try? await Task.sleep(for: .seconds(3600))
            return true
        }
        // Waiting for the work would have given its answer, an hour later.
        #expect(stuck == false)

        // An answer that comes in time is the answer.
        let quick = await UserNotifier.answer(within: .seconds(3600), otherwise: false) { true }
        #expect(quick == true)
    }

    @Test func theScriptStandsInOnlyWhenNotificationCentreDoesNotAnswer() async {
        let scripts = MenuBarTestBox<Int>()
        func delivery(_ answer: UserNotifier.CentreAnswer) async -> UserNotifier.Delivery {
            await UserNotifier.deliver(centre: { answer }, script: {
                scripts.add(1)
                return .script
            })
        }
        #expect(await delivery(.posted) == .notificationCenter)
        // Turned off by the user: not posted in another program's name either.
        #expect(await delivery(.refused) == .notPosted("Sauber's notifications are turned off in System Settings"))
        #expect(scripts.all.isEmpty)
        #expect(await delivery(.unavailable) == .script)
        #expect(scripts.all.count == 1)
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
