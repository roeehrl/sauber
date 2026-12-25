import Foundation
import Testing
@testable import SauberCore

/// Cleaning what the scanner found, on a stand-in Mac. Everything is removed through the
/// clean engine; the tests check what is gone and, above all, what is still there.
@Suite struct SystemJunkCleanTests {
    private let big = SystemJunkFixture.big

    @Test func aCleanRemovesTheJunkAndNothingElse() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        // Junk.
        try fx.file("~/Library/Logs/Big App/a.log", bytes: big)
        try fx.file("~/Library/Logs/Big App/old/b.log")
        try fx.file("~/Library/Logs/loose.log")
        try fx.file("~/Library/Caches/com.example.big/data.bin", bytes: big)
        try fx.file("~/Library/Caches/com.example.big/nested/more.bin")
        try fx.file("~/Library/Caches/Google/Chrome/Default/Cache/data_0")
        try fx.file("~/Library/Caches/Homebrew/downloads/abc--pkg.tar.gz")
        try fx.file("~/Library/Caches/com.example.app.ShipIt/update.abc/App.zip")
        // Not junk.
        try fx.file("~/Library/Application Support/Google/Chrome/Default/History")
        try fx.file("~/Library/Application Support/Big Example/database.sqlite")
        try fx.file("~/Library/Preferences/com.example.big.plist")
        try fx.file("~/Library/Caches/com.apple.nsurlsessiond/Downloads/in-flight")
        try fx.file("~/Library/Caches/CloudKit/state.db")
        try fx.file("~/Library/Caches/go-build/00/object")
        try fx.file("~/Documents/thesis.txt")
        try fx.file("~/.Trash/mine.txt")

        let context = fx.context()
        let scanner = SystemJunkScanner(context: context)
        let report = await scanner.scan()
        let found = report.totals

        // A dry run first: the figures of a real run, with nothing changed.
        let plan = await scanner.cleanRequests(for: report.items.filter(\.selected))
        #expect(plan.held.isEmpty)
        let rehearsal = await context.engine.run(plan.requests, dryRun: true)
        #expect(rehearsal.freedBytes == found.foundBytes)
        #expect(fx.exists("~/Library/Logs/Big App/a.log"))
        #expect(await context.log.entries().isEmpty)

        let summary = await context.engine.run(plan.requests, logTitle: "Clean System Junk")
        #expect(summary.freedBytes == found.foundBytes)
        #expect(summary.removedItems >= 7)
        #expect(summary.outcomes.allSatisfy { $0.failures.isEmpty && $0.skipped == nil })
        #expect(summary.freed(in: .systemJunk) == summary.freedBytes)

        // Folders are emptied and kept; loose files are gone.
        #expect(fx.contents("~/Library/Logs") == ["Big App"])
        #expect(fx.contents("~/Library/Logs/Big App").isEmpty)
        #expect(fx.contents("~/Library/Caches/com.example.big").isEmpty)
        #expect(fx.contents("~/Library/Caches/Google/Chrome").isEmpty)
        #expect(fx.contents("~/Library/Caches/Homebrew/downloads").isEmpty)
        #expect(fx.contents("~/Library/Caches/com.example.app.ShipIt").isEmpty)

        // Everything that is not junk is where it was.
        for kept in [
            "~/Library/Application Support/Google/Chrome/Default/History",
            "~/Library/Application Support/Big Example/database.sqlite",
            "~/Library/Preferences/com.example.big.plist",
            "~/Library/Caches/com.apple.nsurlsessiond/Downloads/in-flight",
            "~/Library/Caches/CloudKit/state.db",
            "~/Library/Caches/go-build/00/object",
            "~/Documents/thesis.txt",
            "~/.Trash/mine.txt",
        ] {
            #expect(fx.exists(kept), "\(kept) must survive a clean")
        }

        // The log says what was removed, and a second scan finds nothing left.
        let entry = try #require(await context.log.entries().first)
        #expect(entry.title == "Clean System Junk")
        #expect(entry.bytes == summary.freedBytes)
        #expect(!entry.details.isEmpty)
        let after = await scanner.scan()
        #expect(after.totals.foundBytes == 0)
        #expect(after.items.isEmpty)
    }

    @Test func anAppOpenedAfterTheScanHoldsItsCacheBack() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.app("Blender", bundleID: "org.blenderfoundation.blender")
        try fx.file("~/Library/Caches/Blender/shaders.bin", bytes: big)
        try fx.file("~/Library/Caches/com.example.other/data.bin", bytes: big)
        try fx.file("~/Library/Caches/Google/Chrome/Default/Cache/data_0")

        // Scanned while everything was closed: all of it is selected.
        let report = await SystemJunkScanner(context: fx.context()).scan()
        let rows = report.items.filter(\.selected)
        #expect(rows.count == 3)
        // The folder is named after the app, not its bundle ID, and is still tied to it.
        #expect(report[.appCaches].row("Blender")?.requiresClosedApps == ["org.blenderfoundation.blender"])

        // Then Blender and Chrome were opened.
        let later = fx.context(running: ["org.blenderfoundation.blender", "com.google.Chrome"])
        let plan = await SystemJunkScanner(context: later).cleanRequests(for: rows)
        let summary = await later.engine.run(plan.requests)

        let skipped = summary.outcomes.filter { $0.skipped != nil }
        #expect(skipped.count == 2)
        #expect(skipped.allSatisfy { $0.skipped?.hasSuffix("is open") == true })
        #expect(fx.exists("~/Library/Caches/Blender/shaders.bin"))
        #expect(fx.exists("~/Library/Caches/Google/Chrome/Default/Cache/data_0"))
        #expect(!fx.exists("~/Library/Caches/com.example.other/data.bin"))
    }

    @Test func rowsThatAreHeldBackAreNeverCleaned() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Caches/com.example.open/data.bin", bytes: big)
        try fx.file("~/Library/Caches/com.example.fresh.ShipIt/update.zip", bytes: big, daysOld: 0)

        let context = fx.context(running: ["com.example.open"])
        let scanner = SystemJunkScanner(context: context)
        let report = await scanner.scan()
        #expect(report.items.count == 2)
        #expect(report.items.allSatisfy { !$0.isCleanable && !$0.selected })
        #expect(report.defaultCleanRequests().isEmpty)

        // Even when asked for by name, a held row becomes a note and not a request.
        let plan = await scanner.cleanRequests(for: report.items)
        #expect(plan.requests.isEmpty)
        #expect(plan.held.count == 2)
        #expect(plan.held.allSatisfy { $0.skipped != nil && $0.freedBytes == 0 })
        #expect(fx.exists("~/Library/Caches/com.example.open/data.bin"))
        #expect(fx.exists("~/Library/Caches/com.example.fresh.ShipIt/update.zip"))
    }

    @Test func updaterFilesThatChangeAfterTheScanAreLeftAlone() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Caches/com.example.app.ShipIt/update.zip", bytes: big)

        let scanner = SystemJunkScanner(context: fx.context())
        let report = await scanner.scan()
        let row = try #require(report[.updaterLeftovers].items.first)
        #expect(row.isCleanable)

        // The updater starts writing again before the clean.
        try fx.file("~/Library/Caches/com.example.app.ShipIt/update.zip", bytes: big, daysOld: 0)
        let plan = await SystemJunkScanner(context: fx.context()).cleanRequests(for: [row])
        #expect(plan.requests.isEmpty)
        #expect(plan.held.first?.skipped == "Changed a moment ago. An update may be running")
    }

    @Test func whatUnpacksWithOldDatesStillCountsAsAnUpdateInFlight() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        let old = try fx.file("~/Library/Caches/com.example.app.ShipIt/update.abc/App.app/Contents/Info.plist", daysOld: 400)
        // The file keeps the date it had in the archive; the folder it was put in is new.
        try FileManager.default.setAttributes(
            [.modificationDate: Date()], ofItemAtPath: old.deletingLastPathComponent().path)
        let row = try #require(await SystemJunkScanner(context: fx.context()).scan()[.updaterLeftovers].items.first)
        #expect(row.blocked == "Changed a moment ago. An update may be running")
    }

    @Test func aFolderThatChangedItsNatureAfterTheScanIsLeftAlone() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Caches/Vendor/data.bin", bytes: big)
        try fx.file("~/Library/Caches/project/data.bin", bytes: big)
        try fx.file("~/Documents/thesis.txt")
        let scanner = SystemJunkScanner(context: fx.context())
        let rows = await scanner.scan().items
        #expect(rows.count == 2)

        // One became a link to the user's documents, in the other a repository was checked out.
        try FileManager.default.removeItem(at: fx.url("~/Library/Caches/Vendor"))
        try FileManager.default.createSymbolicLink(at: fx.url("~/Library/Caches/Vendor"), withDestinationURL: fx.url("~/Documents"))
        try fx.file("~/Library/Caches/project/.git/HEAD")

        let plan = await scanner.cleanRequests(for: rows)
        #expect(plan.requests.isEmpty)
        #expect(plan.held.count == 2)
        #expect(plan.held.allSatisfy { $0.skipped != nil })
        #expect(fx.exists("~/Documents/thesis.txt"))
    }

    @Test func aProfileMadeAfterTheScanKeepsItsFolder() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Caches/robot/data.bin", bytes: big)
        let scanner = SystemJunkScanner(context: fx.context())
        let rows = await scanner.scan().items
        #expect(rows.count == 1)
        try fx.file("~/Library/Caches/robot/profile/Default/Login Data")
        let plan = await scanner.cleanRequests(for: rows)
        #expect(plan.requests.isEmpty)
        #expect(plan.held.map(\.skipped) == [SystemJunkItem.holdsProfile])
    }

    @Test func aCacheARunningProgramNamesIsLeftAlone() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Caches/myserver/data.bin", bytes: big)
        try fx.file("~/Library/Caches/other/data.bin", bytes: big)
        var scanner = SystemJunkScanner(context: fx.context())
        let rows = await scanner.scan().items
        #expect(rows.count == 2)

        // A server started in Terminal is not an app, and it wrote its cache days ago.
        let server = "/usr/local/bin/myserver --cache-dir \(fx.url("~/Library/Caches/myserver").path)"
        scanner.runningCommands = { [server] }
        let plan = await scanner.cleanRequests(for: rows)
        #expect(plan.requests.flatMap(\.paths).map(\.lastPathComponent) == ["other"])
        #expect(plan.held.map(\.skipped) == ["a running program is using it"])
        #expect(plan.held.first?.title == "myserver")

        // Not knowing what runs is the same as it running.
        scanner.runningCommands = { nil }
        let blind = await scanner.cleanRequests(for: rows)
        #expect(blind.requests.isEmpty)
        #expect(blind.held.count == 2)
    }

    @Test func anOpenAppHoldsBackOnlyItsOwnPartOfAFoldedRow() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Caches/Portable Thing/x")
        try fx.file("~/Library/Caches/Other Thing/x")
        let rows = await SystemJunkScanner(context: fx.context()).scan().items
        #expect(rows.map(\.isFolded) == [true])

        let later = fx.context(running: ["com.example.portable-thing"])
        let plan = await SystemJunkScanner(context: later).cleanRequests(for: rows)
        #expect(Set(plan.requests.map(\.id)).count == plan.requests.count)
        let summary = await later.engine.run(plan.requests)
        #expect(summary.outcomes.filter { $0.skipped != nil }.count == 1)
        #expect(fx.exists("~/Library/Caches/Portable Thing/x"))
        #expect(!fx.exists("~/Library/Caches/Other Thing/x"))
    }

    @Test func protectedPlacesAreRefusedEvenIfARowNamedThem() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Keychains/login.keychain-db")
        try fx.file("~/Library/Mail/V10/message.emlx")
        let context = fx.context()

        // A row made by hand that points at places Sauber never touches: the engine says no.
        let rogue = [fx.url("~/Library/Keychains"), fx.url("~/Library/Mail"), fx.url("~/Library")].map { url in
            CleanItem(
                id: "rogue:\(url.lastPathComponent)", ruleID: "rogue", group: "logs", title: url.lastPathComponent,
                evidence: url.path, paths: [url], method: .deleteContents, bytes: 1)
        }
        let row = SystemJunkItem(id: "rogue", kind: .logs, title: "Rogue", evidence: "", what: "", parts: rogue)
        let plan = await SystemJunkScanner(context: context).cleanRequests(for: [row])
        let summary = await context.engine.run(plan.requests)

        #expect(summary.freedBytes == 0)
        #expect(summary.outcomes.allSatisfy { !$0.failures.isEmpty })
        #expect(fx.exists("~/Library/Keychains/login.keychain-db"))
        #expect(fx.exists("~/Library/Mail/V10/message.emlx"))
    }
}
