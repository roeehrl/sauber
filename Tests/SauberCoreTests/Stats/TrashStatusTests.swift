import Foundation
import Testing
@testable import SauberCore

@Suite struct TrashStatusTests {
    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    // MARK: - Looking

    @Test func countsWhatLiesInTheTrashAsFinderDoes() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        try fx.file(".Trash/old-installer.dmg", bytes: 200_000)
        try fx.file(".Trash/notes.txt", bytes: 70_000)
        // A folder is one item, however much is in it.
        try fx.file(".Trash/Project copy/a.bin", bytes: 80_000)
        try fx.file(".Trash/Project copy/deep/b.bin", bytes: 80_000)
        // Finder's own notes are not something the user threw away.
        try fx.file(".Trash/.DS_Store", bytes: 6_148)

        let status = try #require(await TrashStatus.read(fx.context.env))
        #expect(status.items == 3)
        #expect(status.bytes >= 430_000)
        #expect(!status.isEmpty)
        #expect(status.oldest != nil)
    }

    @Test func anEmptyTrashIsEmpty() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        try fx.folder(".Trash")
        let status = try #require(await TrashStatus.read(fx.context.env))
        #expect(status.isEmpty)
        #expect(status.bytes == 0)
        #expect(status.oldest == nil)
    }

    @Test func aTrashThatCannotBeReadSaysNothing() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        // No Trash at all.
        #expect(await TrashStatus.read(fx.context.env) == nil)

        // A Trash that may not be listed, as without Full Disk Access.
        let trash = try fx.folder(".Trash")
        try fx.file(".Trash/secret.bin")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: trash.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: trash.path) }
        #expect(await TrashStatus.read(fx.context.env) == nil)
    }

    @Test func theDemoIsTheMockupAndReadsNothing() async {
        let now = date(2026, 12, 25)
        let status = await TrashStatus.read(SystemEnvironment(
            home: URL(fileURLWithPath: "/nonexistent/home"), isDemo: true, now: { now }))
        #expect(status == TrashStatus.demo(now: now))
        #expect(status?.title() == "Trash holds 0.5 GB")
        #expect(status?.detail(now: now) == "37 items, oldest from October")
    }

    // MARK: - Words

    @Test func theDetailSaysHowManyAndSinceWhen() {
        let now = date(2026, 12, 25)
        func detail(_ items: Int, _ oldest: Date?) -> String {
            TrashStatus(bytes: 1, items: items, oldest: oldest).detail(now: now)
        }
        #expect(detail(37, date(2026, 10, 3)) == "37 items, oldest from October")
        #expect(detail(1, date(2026, 10, 3)) == "1 item, from October")
        #expect(detail(2_400, date(2026, 12, 2)) == "2,400 items, oldest from this month")
        #expect(detail(4, date(2026, 12, 25)) == "4 items, oldest from today")
        // A month name alone would be read as this year's.
        #expect(detail(4, date(2025, 12, 3)) == "4 items, oldest from December 2025")
        #expect(detail(4, date(2026, 1, 30)) == "4 items, oldest from January")
        #expect(detail(4, date(2024, 3, 1)) == "4 items, oldest from March 2024")
        #expect(detail(4, nil) == "4 items")
    }

    @Test func sizesAreInGigabytesFromATenthOfOne() {
        func size(_ bytes: Int64, _ units: ByteUnits = .decimal) -> String {
            TrashStatus(bytes: bytes, items: 1, oldest: nil).size(units: units)
        }
        #expect(size(500_000_000) == "0.5 GB")
        #expect(size(500_000_000, .binary) == "0.5 GB")
        #expect(size(12_340_000_000) == "12.3 GB")
        #expect(size(64_000_000) == "64 MB")
        #expect(size(0) == "0 KB")
    }

    // MARK: - Emptying

    @Test func aQuestionOnlyHoldsForTheTrashItNamed() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        try fx.file(".Trash/old-installer.dmg", bytes: 200_000)
        try fx.file(".Trash/notes.txt", bytes: 70_000)
        let asked = try #require(await TrashStatus.read(fx.context.env))
        // Looked at again and nothing has changed: the question still stands.
        #expect(try #require(await TrashStatus.read(fx.context.env)).holdsTheSame(as: asked))

        // Something else is thrown away before the answer comes. What the question named
        // is no longer what would be deleted.
        try fx.file(".Trash/thesis.pages", bytes: 90_000)
        let now = try #require(await TrashStatus.read(fx.context.env))
        #expect(!now.holdsTheSame(as: asked))
        // The same number of things with another size is not the same Trash either.
        #expect(!TrashStatus(bytes: asked.bytes + 1, items: asked.items, oldest: asked.oldest).holdsTheSame(as: asked))
        // When the oldest thing was thrown away does not matter to what is deleted.
        #expect(TrashStatus(bytes: asked.bytes, items: asked.items, oldest: nil).holdsTheSame(as: asked))
    }

    @Test func theRequestEmptiesTheTrashAndKeepsTheFolder() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        try fx.file(".Trash/old-installer.dmg", bytes: 200_000)
        try fx.file(".Trash/Project copy/deep/b.bin", bytes: 80_000)
        try fx.file(".Trash/.DS_Store", bytes: 6_148)
        // Things that are not in the Trash and must still be there afterwards.
        try fx.file("Documents/thesis.pages")
        try fx.file(".Trashes-are-not-this/keep.bin")
        let context = fx.context

        let request = try #require(TrashStatus.emptyRequest(context.env))
        #expect(request.method == .deleteContents)
        #expect(request.paths == [fx.url(".Trash")])

        // A dry run changes nothing and says what a real run would free.
        let rehearsal = await context.engine.run([request], dryRun: true)
        #expect(rehearsal.dryRun)
        #expect(rehearsal.freedBytes >= 280_000)
        #expect(fx.exists(".Trash/old-installer.dmg"))

        let summary = await context.engine.run([request], logTitle: "Empty Trash")
        #expect(summary.freedBytes >= 280_000)
        #expect(summary.outcomes.allSatisfy { $0.failures.isEmpty && $0.skipped == nil })
        #expect(FSScan.isFolder(fx.url(".Trash")))
        #expect(FSScan.children(fx.url(".Trash")).isEmpty)
        #expect(fx.exists("Documents/thesis.pages"))
        #expect(fx.exists(".Trashes-are-not-this/keep.bin"))

        let after = try #require(await TrashStatus.read(context.env))
        #expect(after.isEmpty)

        // The log has the line, with every path that went.
        let entry = try #require(await context.log.entries().first)
        #expect(entry.kind == .clean)
        #expect(entry.title == "Empty Trash")
        #expect(entry.details.contains { $0.path.hasSuffix("/.Trash/old-installer.dmg") })
        #expect(entry.details.allSatisfy { $0.path.contains("/.Trash/") })
    }

    @Test func whatIsThrownAwayAfterTheQuestionStays() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        try fx.file(".Trash/old-installer.dmg", bytes: 200_000)
        let context = fx.context
        let agreed = try #require(await TrashStatus.read(context.env))
        try fx.file(".Trash/thesis.pages", bytes: 90_000)
        let request = try #require(TrashStatus.emptyRequest(context.env, seen: agreed))
        _ = await context.engine.run([request], logTitle: "Empty Trash")
        #expect(!fx.exists(".Trash/old-installer.dmg"))
        #expect(fx.exists(".Trash/thesis.pages"))
    }

    @Test func theTrashMayBeEmptiedButNeverRemoved() throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let trash = try fx.folder(".Trash")
        let safety = PathSafety(env: fx.context.env)
        #expect(safety.isSafe(trash, method: .deleteContents))
        #expect(!safety.isSafe(trash, method: .delete))
        #expect(!safety.isSafe(trash, method: .trash))
        // No other top-level folder of home may be emptied like the Trash.
        let documents = try fx.folder("Documents")
        #expect(!safety.isSafe(documents, method: .deleteContents))
    }

    @Test func aTrashThatIsALinkToSomewhereElseIsLeftAlone() async throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        try fx.file("Documents/thesis.pages")
        // Someone made ~/.Trash point at Documents. Emptying it would empty Documents.
        try FileManager.default.createSymbolicLink(at: fx.url(".Trash"), withDestinationURL: fx.url("Documents"))
        let env = fx.context.env

        #expect(await TrashStatus.read(env) == nil)
        #expect(TrashStatus.emptyRequest(env) == nil)
        #expect(fx.exists("Documents/thesis.pages"))
    }

    @Test func aMissingTrashHasNothingToEmpty() throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        #expect(TrashStatus.emptyRequest(fx.context.env) == nil)
    }
}
