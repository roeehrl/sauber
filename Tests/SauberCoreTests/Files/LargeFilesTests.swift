import Darwin
import Foundation
import Testing
@testable import SauberCore

@Suite struct LargeFilesTests {
    /// A fixture whose "large" starts at 100 KB, so the files can stay small.
    private func fixture() throws -> FilesFixture {
        let f = try FilesFixture()
        f.context.settings.update { $0.largeFileMinimumBytes = 100_000 }
        return f
    }

    /// A big file last read and last changed long ago.
    private func old(_ f: FilesFixture, _ path: String) throws {
        try f.write(path, bytes: 300_000)
        f.age(path, openedDaysAgo: 800, changedDaysAgo: 900)
    }

    private func scan(_ f: FilesFixture, signals: LargeFilesScanner.Signals = FilesFixture.noSignals) async -> LargeFilesReport {
        await LargeFilesScanner(context: f.context, signals: signals).scan()
    }

    // MARK: - What is listed

    @Test func listsBigFilesLeftUnopenedAndNothingElse() async throws {
        let f = try fixture()
        defer { f.remove() }
        try old(f, "Downloads/old-big.iso")
        try old(f, "Movies/Exports/render.mp4")
        // Too small.
        try f.write("Downloads/old-small.txt", bytes: 1_000)
        f.age("Downloads/old-small.txt", openedDaysAgo: 800, changedDaysAgo: 900)
        // Read a few days ago.
        try f.write("Documents/recent-big.zip", bytes: 300_000)
        f.age("Documents/recent-big.zip", openedDaysAgo: 3, changedDaysAgo: 900)
        // Changed a few days ago, whatever its access time says.
        try f.write("Documents/changed.sql", bytes: 300_000)
        f.age("Documents/changed.sql", openedDaysAgo: 800, changedDaysAgo: 5)

        let report = await scan(f)

        #expect(report.files.map(\.name) == ["old-big.iso", "render.mp4"])
        #expect(report.files.first?.folder == "~/Downloads")
        #expect(report.files.last?.folder == "~/Movies/Exports")
        #expect(report.files.map(\.kind) == [.diskImage, .video])
        #expect(report.totals.items == 2)
        #expect(report.headline == "2 files over 100 KB, unopened for a year or more")
    }

    @Test func nothingIsSelectedForTheUser() async throws {
        let f = try fixture()
        defer { f.remove() }
        try old(f, "Downloads/old-big.iso")

        let report = await scan(f)

        #expect(report.totals.foundBytes > 0)
        #expect(report.totals.safeBytes == 0)
        #expect(report.totals.reviewBytes == report.totals.foundBytes)
        #expect(report.totals.foundBytes == report.files.reduce(0) { $0 + $1.bytes })
    }

    @Test func staysOutOfPlacesThatAreNotTheUsersToSort() async throws {
        let f = try fixture()
        defer { f.remove() }
        f.context.settings.update { $0.exclusions = ["~/Excluded"] }
        let skipped = [
            "Library/Caches/huge.bin",                                    // ~/Library
            ".hidden/secret.bin",                                         // a hidden folder
            ".Trash/trashed.iso",                                         // the Trash
            "Applications/Thing.app/Contents/big.bin",                    // inside an app
            "Pictures/Photos Library.photoslibrary/originals/big.heic",   // inside a photo library
            "Music/Synth.vstx/Contents/Resources/big.bin",                // inside a bundle of an unknown type
            "Projects/app/node_modules/dep/big.node",                     // a package manager's folder
            "Projects/app/build/out.o",                                   // build output beside a project file
            "Documents/VMs/disk.qcow2",                                   // a type PathSafety protects
            "Excluded/big.iso",                                           // excluded in Settings
            "Documents/.hidden-file.iso",                                 // a hidden file
        ]
        for path in skipped { try old(f, path) }
        try f.write("Projects/app/package.json", bytes: 10)
        try f.write("Music/Synth.vstx/Contents/Info.plist", bytes: 10)
        // These look similar but are the user's own.
        try old(f, "Projects/build/keep.iso")                 // "build" with no project beside it
        try old(f, "Documents/Notes v2.5/inside.zip")         // a dot in a folder's name is not a package
        // A link to a big file is not a big file.
        try old(f, "Downloads/real.iso")
        try FileManager.default.createSymbolicLink(at: f.url("Documents/link.iso"), withDestinationURL: f.url("Downloads/real.iso"))

        let report = await scan(f)

        #expect(Set(report.files.map(\.name)) == ["keep.iso", "inside.zip", "real.iso"])
    }

    @Test func everythingListedPassesTheSafetyCheck() async throws {
        let f = try fixture()
        defer { f.remove() }
        try old(f, "Downloads/old-big.iso")
        try old(f, "Documents/Archive/2019.tar.gz")

        let report = await scan(f)
        let safety = PathSafety(env: f.context.env)

        #expect(!report.files.isEmpty)
        for file in report.files {
            #expect(safety.isSafe(file.url, method: .trash))
        }
    }

    // MARK: - "Last opened"

    @Test func lastOpenedIsTheLaterOfSpotlightAndTheAccessTime() async throws {
        let f = try fixture()
        defer { f.remove() }
        try old(f, "Downloads/opened-in-finder.iso")
        try old(f, "Downloads/never-opened.iso")
        let recently = f.now.addingTimeInterval(-10 * 86_400)
        let longAgo = f.now.addingTimeInterval(-1_000 * 86_400)
        let signals = LargeFilesScanner.Signals(
            lastUsed: { $0.lastPathComponent == "opened-in-finder.iso" ? recently : longAgo },
            added: { _ in nil })

        let report = await scan(f, signals: signals)

        // Spotlight says the first was opened ten days ago: it is not old.
        #expect(report.files.map(\.name) == ["never-opened.iso"])
        // For the second Spotlight's date is older than the access time, so the access time counts.
        let shown = try #require(report.files.first?.lastOpened)
        #expect(abs(shown.timeIntervalSince(f.now.addingTimeInterval(-800 * 86_400))) < 2)
    }

    @Test func aFileThatArrivedRecentlyIsNotOld() async throws {
        let f = try fixture()
        defer { f.remove() }
        // A copy keeps its original's dates. Only the day it arrived shows it is new here.
        try old(f, "Downloads/copied-yesterday.iso")
        try old(f, "Downloads/here-for-years.iso")
        let yesterday = f.now.addingTimeInterval(-86_400)
        let signals = LargeFilesScanner.Signals(
            lastUsed: { _ in nil },
            added: { $0.hasSuffix("copied-yesterday.iso") ? yesterday : nil })

        let report = await scan(f, signals: signals)

        #expect(report.files.map(\.name) == ["here-for-years.iso"])
    }

    @Test func theSystemsOwnDatesKeepAFreshFixtureOffTheList() async throws {
        let f = try fixture()
        defer { f.remove() }
        // Made a moment ago and given old dates by hand, as a copy would have.
        try old(f, "Downloads/just-made.iso")
        // Only a volume that keeps the day a file arrived can tell.
        guard FileFacts.dateAdded(f.url("Downloads/just-made.iso").path) != nil else { return }

        let report = await LargeFilesScanner(context: f.context).scan()

        #expect(report.files.isEmpty)
    }

    @Test func settingsDecideWhatCountsAsLargeAndOld() async throws {
        let f = try fixture()
        defer { f.remove() }
        try f.write("Documents/half-year.zip", bytes: 300_000)
        f.age("Documents/half-year.zip", openedDaysAgo: 200, changedDaysAgo: 200)

        #expect(await scan(f).files.isEmpty)

        f.context.settings.update { $0.oldFileMinimumDays = 180 }
        let report = await scan(f)
        #expect(report.files.map(\.name) == ["half-year.zip"])
        #expect(report.minimumDays == 180)
        #expect(report.headline == "1 file over 100 KB, unopened for 6 months or more")

        f.context.settings.update { $0.largeFileMinimumBytes = 5_000_000 }
        #expect(await scan(f).files.isEmpty)
    }

    // MARK: - Facts

    @Test func readsWhereAFileWasDownloadedFrom() async throws {
        let f = try fixture()
        defer { f.remove() }
        try f.write("Downloads/ubuntu.iso", bytes: 300_000)
        let path = f.url("Downloads/ubuntu.iso").path
        let addresses = ["https://releases.ubuntu.com/26.04/ubuntu.iso", "https://www.ubuntu.com/download"]
        let plist = try PropertyListSerialization.data(fromPropertyList: addresses, format: .binary, options: 0)
        let status = plist.withUnsafeBytes {
            setxattr(path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, $0.count, 0, 0)
        }
        try #require(status == 0)
        f.age("Downloads/ubuntu.iso", openedDaysAgo: 800, changedDaysAgo: 900)

        #expect(FileFacts.whereFroms(path) == addresses)
        let report = await scan(f)
        #expect(report.files.first?.downloadedFrom == "releases.ubuntu.com")
    }

    @Test func aFileThatWasNotDownloadedHasNoSource() async throws {
        let f = try fixture()
        defer { f.remove() }
        try old(f, "Documents/made-here.zip")

        #expect(FileFacts.whereFroms(f.url("Documents/made-here.zip").path).isEmpty)
        #expect(await scan(f).files.first?.downloadedFrom == nil)
        #expect(FileFacts.host(in: ["not an address", "https://www.example.org/a"]) == "example.org")
        #expect(FileFacts.host(in: []) == nil)
    }

    @Test func kindsAreToldFromTheName() {
        #expect(FileKind.of("ubuntu-26.04-desktop-arm64.iso") == .diskImage)
        #expect(FileKind.of("Screen Recording 2025-02-11.mov") == .video)
        #expect(FileKind.of("archive-2024-11.tar.gz") == .archive)
        #expect(FileKind.of("Xcode_26.1.xip") == .archive)
        #expect(FileKind.of("db-dump-2025-01.sql") == .databaseDump)
        #expect(FileKind.of("node-v24.2.0.pkg") == .installer)
        #expect(FileKind.of("dataset-2025.parquet") == .data)
        #expect(FileKind.of("brand-assets.sketch") == .designFile)
        #expect(FileKind.of("IMG_4821.HEIC") == .photo)
        #expect(FileKind.of("README") == .other)
        #expect(FileKind.title(for: "old-vm-snapshot.qcow2") == "Disk image")
        #expect(FileKind.title(for: "notes.xyz") == "XYZ file")
        #expect(FileKind.title(for: "README") == "File")
    }

    @Test func phrasesReadAsInTheDesign() {
        #expect(FilePhrases.sizeFloor(1_000_000_000) == "1 GB")
        #expect(FilePhrases.sizeFloor(2_500_000_000) == "2.5 GB")
        #expect(FilePhrases.sizeFloor(500_000_000) == "500 MB")
        #expect(FilePhrases.age(days: 365) == "a year")
        #expect(FilePhrases.age(days: 730) == "2 years")
        #expect(FilePhrases.age(days: 90) == "3 months")
        #expect(FilePhrases.age(days: 45) == "45 days")
        #expect(FilePhrases.ageCounted(days: 365) == "1 year")
    }

    // MARK: - The sample data

    @Test func theSampleDataAddsUp() async {
        let report = LargeFilesReport.demo()

        #expect(report.totals == SectionTotals(foundBytes: 24_600_000_000, safeBytes: 0, reviewBytes: 24_600_000_000, items: 11))
        #expect(report.headline == "11 files over 1 GB, unopened for a year or more")
        #expect(report.files.reduce(0) { $0 + $1.bytes } == report.totals.foundBytes)
        #expect(report.files.count == 11)
        #expect(report.files.map(\.name).prefix(3) == ["Summer trip 2023.mov", "Old Mac backup.dmg", "Screen Recording 2025-02-11.mov"])
        #expect(report.files.map(\.kindTitle) == [
            "Video", "Disk image", "Video", "Video", "Disk image", "Archive", "Archive", "Video", "Disk image",
            "Archive", "Video",
        ])
        #expect(report.files.map { ByteFormat.string($0.bytes) } == [
            "5.2 GB", "4.1 GB", "3.3 GB", "2.6 GB", "1.9 GB", "1.8 GB", "1.4 GB", "1.2 GB", "1.1 GB", "1.0 GB", "1.0 GB",
        ])
        let first = report.files[4]
        #expect(first.folder == "~/Downloads")
        #expect(first.downloadedFrom == "downloads.pixelbarn.example")
        #expect(first.read == "An installer image you used once. It can be downloaded again, so this is one of the easier calls.")

        // The three rows the picture shows ticked.
        let ticked = report.files.filter { LargeFilesReport.demoTicked.contains($0.id) }
        #expect(ticked.count == 3)
        #expect(ByteFormat.string(ticked.reduce(0) { $0 + $1.bytes }) == "6.3 GB")

        // In the demo the scanner hands this out without looking at the disk.
        let scanned = await LargeFilesScanner(context: .demo()).scan()
        #expect(scanned.totals == report.totals)
        #expect(scanned.files.map(\.id) == report.files.map(\.id))
    }

    @Test func removingFilesBringsTheTotalsUpToDate() {
        var report = LargeFilesReport.found(
            [
                LargeFile(path: "/h/a.iso", name: "a.iso", folder: "~", kind: .diskImage, bytes: 3_000_000_000,
                          created: .distantPast, modified: .distantPast, lastOpened: .distantPast),
                LargeFile(path: "/h/b.mov", name: "b.mov", folder: "~", kind: .video, bytes: 2_000_000_000,
                          created: .distantPast, modified: .distantPast, lastOpened: .distantPast),
            ],
            minimumBytes: 1_000_000_000, minimumDays: 365)
        #expect(report.headline == "2 files over 1 GB, unopened for a year or more")

        report.remove(["/h/a.iso"])
        #expect(report.files.map(\.name) == ["b.mov"])
        #expect(report.totals == SectionTotals(foundBytes: 2_000_000_000, safeBytes: 0, reviewBytes: 2_000_000_000, items: 1))
        #expect(report.headline == "1 file over 1 GB, unopened for a year or more")

        report.remove(["/h/b.mov"])
        #expect(report.totals == .zero)
        #expect(report.headline == "No files over 1 GB left unopened for a year")
    }

    // MARK: - Moving to the Trash

    @Test func aDryRunChangesNothing() async throws {
        let f = try fixture()
        defer { f.remove() }
        try old(f, "Downloads/old-big.iso")
        let file = try #require(await scan(f).files.first)
        let request = CleanRequest(id: file.id, section: .largeFiles, title: file.name, paths: [file.url], method: .trash)

        let summary = await f.context.engine.run([request], dryRun: true)

        #expect(summary.dryRun)
        #expect(summary.freedBytes == file.bytes)
        #expect(FSScan.exists(file.url))
        #expect(await f.context.journal.restorable().isEmpty)
    }

    @Test func filesGoToTheTrashAndCanBePutBack() async throws {
        let f = try fixture()
        defer { f.remove() }
        try old(f, "Downloads/old-big.iso")
        try old(f, "Downloads/stays.iso")
        let report = await scan(f)
        let file = try #require(report.files.first { $0.name == "old-big.iso" })
        let removal = report.removal(of: [file.id])
        #expect(removal.changed.isEmpty)
        #expect(removal.requests.allSatisfy { $0.method == .trash && $0.section == .largeFiles })

        let summary = await f.context.engine.run(removal.requests)
        let trashed = await f.context.journal.restorable()

        #expect(summary.removedItems == 1)
        #expect(summary.freedBytes == file.bytes)
        #expect(!FSScan.exists(file.url))
        #expect(FSScan.exists(f.url("Downloads/stays.iso")))
        #expect(trashed.count == 1)
        #expect(trashed.first?.original == file.path)

        // "They go to the Trash, so you can put them back."
        let item = try #require(trashed.first)
        try await f.context.journal.putBack(item.id)
        #expect(FSScan.exists(file.url))
    }

    @Test func aFileThatChangedSinceTheScanIsLeftAlone() async throws {
        let f = try fixture()
        defer { f.remove() }
        try old(f, "Downloads/edited.iso")
        try old(f, "Downloads/gone.iso")
        try old(f, "Downloads/same.iso")
        let report = await scan(f)

        try f.write("Downloads/edited.iso", bytes: 300_000, seed: 2)
        try FileManager.default.removeItem(at: f.url("Downloads/gone.iso"))

        let removal = report.removal(of: Set(report.files.map(\.id)))
        #expect(removal.requests.map(\.title) == ["same.iso"])
        #expect(Set(removal.changed) == ["edited.iso", "gone.iso"])
    }

    @Test func aFileWithTwoNamesIsListedOnce() async throws {
        let f = try fixture()
        defer { f.remove() }
        try old(f, "Movies/film.mov")
        try FileManager.default.linkItem(at: f.url("Movies/film.mov"), to: f.url("Movies/film again.mov"))

        let report = await scan(f)
        #expect(report.files.count == 1)
        #expect(report.totals.foundBytes == report.files.first?.bytes)
    }

    @Test func exclusionsIgnoreCaseAsTheDiskDoes() async throws {
        let f = try fixture()
        defer { f.remove() }
        f.context.settings.update { $0.exclusions = ["~/documents/archive"] }
        try old(f, "Documents/Archive/big.zip")
        try old(f, "Documents/Archive 2/big.zip")

        #expect(await scan(f).files.map(\.folder) == ["~/Documents/Archive 2"])
    }
}
