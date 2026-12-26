import Darwin
import Foundation
import Testing
@testable import SauberCore

@Suite struct DuplicatesScannerTests {
    /// A fixture whose smallest compared file is 50 KB, so the files can stay small.
    private func fixture() throws -> FilesFixture {
        let f = try FilesFixture()
        f.context.settings.update { $0.duplicateMinimumBytes = 50_000 }
        return f
    }

    private func scan(_ f: FilesFixture) async -> DuplicatesReport {
        await DuplicatesScanner(context: f.context).scan()
    }

    /// Three identical files made 30, 20 and 10 days ago.
    private func threeReports(_ f: FilesFixture) throws {
        try f.write("Documents/Reports/report.pdf", bytes: 200_000, seed: 5)
        try f.write("Downloads/report.pdf", bytes: 200_000, seed: 5)
        try f.write("Desktop/report copy.pdf", bytes: 200_000, seed: 5)
        try f.setCreated("Documents/Reports/report.pdf", daysAgo: 30)
        try f.setCreated("Downloads/report.pdf", daysAgo: 20)
        try f.setCreated("Desktop/report copy.pdf", daysAgo: 10)
    }

    // MARK: - Identical files

    @Test func findsFilesWithTheSameContents() async throws {
        let f = try fixture()
        defer { f.remove() }
        try threeReports(f)
        try f.write("Documents/unrelated.pdf", bytes: 200_000, seed: 6)

        let report = await scan(f)

        #expect(report.exact.count == 1)
        let set = try #require(report.exact.first)
        #expect(set.match == .exact)
        #expect(set.name == "report.pdf")
        #expect(set.kind == .pdf)
        #expect(set.copies.allSatisfy { $0.logicalBytes == 200_000 })
        #expect(set.eachBytes == set.copies[0].bytes)
        // Oldest first.
        #expect(set.copies.map(\.displayPath) == [
            "~/Documents/Reports/report.pdf", "~/Downloads/report.pdf", "~/Desktop/report copy.pdf",
        ])
        #expect(report.exactFiles == 3)
        #expect(report.headline == "2 copies in 1 set")
        #expect(report.totals.items == 2)
        #expect(report.totals.safeBytes == 0)
        #expect(report.totals.foundBytes == report.totals.reviewBytes)
        #expect(report.totals.foundBytes == set.copies[1].bytes + set.copies[2].bytes)
    }

    @Test func theSameSizeIsNotEnough() async throws {
        let f = try fixture()
        defer { f.remove() }
        // The same length, and the same first and last 64 KB: only the middle differs.
        let one = FilesFixture.bytes(300_000, seed: 9)
        var two = one
        two[150_000] ^= 0xFF
        // The same length and a different first block.
        var three = one
        three[10] ^= 0x01
        try f.write("Documents/one.bin", data: one)
        try f.write("Documents/two.bin", data: two)
        try f.write("Documents/three.bin", data: three)

        #expect(await scan(f).exact.isEmpty)
    }

    @Test func smallFilesAreComparedInFullByTheFirstPass() async throws {
        let f = try fixture()
        defer { f.remove() }
        // 100 KB is under twice the edge size, so the quick fingerprint reads all of it.
        try f.write("Documents/a.dat", bytes: 100_000, seed: 17)
        try f.write("Desktop/b.dat", bytes: 100_000, seed: 17)
        var other = FilesFixture.bytes(100_000, seed: 17)
        other[50_000] ^= 0xFF
        try f.write("Downloads/c.dat", data: other)

        let report = await scan(f)

        #expect(report.exact.count == 1)
        #expect(report.exact.first?.copies.map(\.name).sorted() == ["a.dat", "b.dat"])
    }

    @Test func filesBelowTheMinimumAreLeftOut() async throws {
        let f = try fixture()
        defer { f.remove() }
        try f.write("Documents/s1.txt", bytes: 1_000, seed: 14)
        try f.write("Documents/s2.txt", bytes: 1_000, seed: 14)

        #expect(await scan(f).exact.isEmpty)

        f.context.settings.update { $0.duplicateMinimumBytes = 500 }
        #expect(await scan(f).exact.count == 1)
    }

    @Test func staysOutOfTheSamePlacesAsLargeFiles() async throws {
        let f = try fixture()
        defer { f.remove() }
        f.context.settings.update { $0.exclusions = ["~/Excluded"] }
        let pairs = [
            ("Library/a.bin", "Library/b.bin"),
            ("Code/app/node_modules/a.bin", "Code/app/node_modules/b.bin"),
            ("Applications/One.app/Contents/x.bin", "Applications/Two.app/Contents/x.bin"),
            (".cache/a.bin", ".cache/b.bin"),
            ("Excluded/a.bin", "Excluded/b.bin"),
            ("Documents/VMs/a.vmdk", "Documents/VMs/b.vmdk"),
        ]
        for (index, pair) in pairs.enumerated() {
            try f.write(pair.0, bytes: 90_000, seed: UInt64(20 + index))
            try f.write(pair.1, bytes: 90_000, seed: UInt64(20 + index))
        }

        #expect(await scan(f).exact.isEmpty)
    }

    // MARK: - Hard links and clones

    @Test func twoNamesForOneFileAreOneFile() async throws {
        let f = try fixture()
        defer { f.remove() }
        try f.write("Documents/h1.dat", bytes: 120_000, seed: 11)
        try FileManager.default.linkItem(at: f.url("Documents/h1.dat"), to: f.url("Documents/h2.dat"))

        #expect(await scan(f).exact.isEmpty)
    }

    @Test func aHardLinkedCopyFreesNothingAndIsNotTicked() async throws {
        let f = try fixture()
        defer { f.remove() }
        try f.write("Music/song.wav", bytes: 180_000, seed: 12)
        try FileManager.default.linkItem(at: f.url("Music/song.wav"), to: f.url("Music/song-link.wav"))
        try f.write("Desktop/song.wav", bytes: 180_000, seed: 12)
        try f.setCreated("Desktop/song.wav", daysAgo: 40)

        let report = await scan(f)

        let set = try #require(report.exact.first)
        #expect(set.copies.count == 2)
        let linked = try #require(set.copies.first { $0.hardLinks > 1 })
        let single = try #require(set.copies.first { $0.hardLinks == 1 })
        #expect(single.displayPath == "~/Desktop/song.wav")
        // The single file is the older one, so it stays, and the linked one would be the copy
        // to remove. Its other name keeps the data on disk, so that frees nothing.
        #expect(set.keeper(.oldest)?.id == single.id)
        #expect(set.defaultRemovals(keeping: single.id).isEmpty)
        #expect(set.frees(removing: [linked.id]) == 0)
        #expect(report.totals.foundBytes == 0)
        #expect(report.totals.items == 0)
    }

    @Test func clonesShareTheirStorageSoRemovingOneFreesNothing() async throws {
        let f = try fixture()
        defer { f.remove() }
        try f.write("Movies/clip.mov", bytes: 400_000, seed: 13)
        // Only APFS can clone. Elsewhere there is nothing to check.
        guard clonefile(f.url("Movies/clip.mov").path, f.url("Movies/clip copy.mov").path, 0) == 0 else { return }
        try f.write("Desktop/clip.mov", bytes: 400_000, seed: 13)
        try f.setCreated("Desktop/clip.mov", daysAgo: 1)
        try f.setCreated("Movies/clip.mov", daysAgo: 50)
        try f.setCreated("Movies/clip copy.mov", daysAgo: 50)

        let report = await scan(f)

        let set = try #require(report.exact.first)
        #expect(set.copies.count == 3)
        let clones = set.copies.filter { $0.cloneID != nil }
        let separate = try #require(set.copies.first { $0.cloneID == nil })
        #expect(clones.count == 2)
        #expect(Set(clones.map(\.cloneID)).count == 1)
        #expect(separate.displayPath == "~/Desktop/clip.mov")

        // One clone stays: removing the other clone returns nothing.
        #expect(set.frees(removing: [clones[1].id]) == 0)
        // Both clones go and the separate copy stays: their shared blocks come back once.
        #expect(set.frees(removing: Set(clones.map(\.id))) == clones[0].bytes)
        // A clone is kept (it is the oldest): only the separate copy is ticked.
        let kept = try #require(set.keeper(.oldest))
        #expect(kept.cloneID != nil)
        #expect(set.defaultRemovals(keeping: kept.id) == [separate.id])
        #expect(report.totals.items == 1)
        #expect(report.totals.foundBytes == separate.bytes)
    }

    @Test func aCloneWhosePartnerIsOutOfSightFreesNothing() async throws {
        let f = try fixture()
        defer { f.remove() }
        // The partner sits in a hidden folder, where the scan does not look.
        try f.write(".store/clip.mov", bytes: 400_000, seed: 13)
        try FileManager.default.createDirectory(at: f.url("Movies"), withIntermediateDirectories: true)
        guard clonefile(f.url(".store/clip.mov").path, f.url("Movies/one.mov").path, 0) == 0,
              clonefile(f.url(".store/clip.mov").path, f.url("Movies/two.mov").path, 0) == 0
        else { return }
        try f.write("Desktop/clip.mov", bytes: 400_000, seed: 13)
        try f.setCreated("Desktop/clip.mov", daysAgo: 50)

        let report = await scan(f)

        let set = try #require(report.exact.first)
        let clones = Set(set.copies.filter { $0.cloneID != nil }.map(\.id))
        #expect(clones.count == 2)
        #expect(set.keeper(.oldest)?.displayPath == "~/Desktop/clip.mov")
        // Even with both gone the hidden one holds the blocks.
        #expect(set.frees(removing: clones) == 0)
        #expect(set.defaultRemovals(keeping: f.url("Desktop/clip.mov").path).isEmpty)
        #expect(report.totals.foundBytes == 0)
    }

    // MARK: - Which copy stays

    @Test func theSettingPicksTheCopyThatStays() async throws {
        let f = try fixture()
        defer { f.remove() }
        try threeReports(f)

        let oldest = await scan(f)
        let set = try #require(oldest.exact.first)
        #expect(oldest.keep == .oldest)
        #expect(set.keeper(.oldest)?.displayPath == "~/Documents/Reports/report.pdf")
        #expect(set.keeper(.newest)?.displayPath == "~/Desktop/report copy.pdf")

        f.context.settings.update { $0.keepDuplicate = .newest }
        let newest = await scan(f)
        #expect(newest.keep == .newest)
        let plan = DuplicatePlan(sets: newest.exact, keep: newest.keep)
        let again = try #require(newest.exact.first)
        #expect(plan.keptID(in: again) == again.keeper(.newest)?.id)
        #expect(plan.removals(in: again).map(\.displayPath) == ["~/Documents/Reports/report.pdf", "~/Downloads/report.pdf"])
    }

    // MARK: - Copies that are part of something

    @Test func copiesInsideProjectsAndLibrariesAreNotTicked() async throws {
        let f = try fixture()
        defer { f.remove() }
        try f.write("Downloads/logo.png", bytes: 200_000, seed: 30)
        try f.write("Desktop/logo.png", bytes: 200_000, seed: 30)
        try f.write("Code/site/public/img/logo.png", bytes: 200_000, seed: 30)
        try f.write("Code/app/logo.png", bytes: 200_000, seed: 30)
        try f.write("Music/Music/Media.localized/logo.png", bytes: 200_000, seed: 30)
        try f.write("Code/site/.git/HEAD", bytes: 10)
        try f.write("Code/app/App.xcodeproj/project.pbxproj", bytes: 10)
        // Dot files kept in git do not turn the whole home folder into a project.
        try f.write(".git/HEAD", bytes: 10)
        try f.setCreated("Downloads/logo.png", daysAgo: 90)

        let report = await scan(f)

        let set = try #require(report.exact.first)
        #expect(set.copies.count == 5)
        func owner(_ path: String) -> String? { set.copies.first { $0.displayPath == path }?.partOf }
        #expect(owner("~/Code/site/public/img/logo.png") == "a code project")
        #expect(owner("~/Code/app/logo.png") == "a code project")
        #expect(owner("~/Music/Music/Media.localized/logo.png") == "the Music library")
        #expect(owner("~/Desktop/logo.png") == nil)
        #expect(set.defaultRemovals(keeping: f.url("Downloads/logo.png").path) == [f.url("Desktop/logo.png").path])
        #expect(report.totals.items == 1)
    }

    // MARK: - Moving to the Trash

    @Test func aSetWhoseKeptCopyChangedIsLeftAlone() async throws {
        let f = try fixture()
        defer { f.remove() }
        try threeReports(f)
        let report = await scan(f)
        let set = try #require(report.exact.first)
        let plan = DuplicatePlan(sets: report.exact, keep: .oldest)
        #expect(plan.removal(for: report.exact, checkingDisk: true).requests.count == 2)

        // The copy that was to stay is edited after the scan: the others may now be the
        // only copies of what the scan saw.
        let handle = try FileHandle(forWritingTo: f.url("Documents/Reports/report.pdf"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data([1, 2, 3]))
        try handle.close()

        let removal = plan.removal(for: [set], checkingDisk: true)
        #expect(removal.requests.isEmpty)
        #expect(removal.skipped.count == 1)
    }

    @Test func aMarkedCopyThatChangedIsLeftAlone() async throws {
        let f = try fixture()
        defer { f.remove() }
        try threeReports(f)
        let report = await scan(f)
        let plan = DuplicatePlan(sets: report.exact, keep: .oldest)

        try FileManager.default.removeItem(at: f.url("Downloads/report.pdf"))
        try f.write("Downloads/report.pdf", bytes: 200_000, seed: 99)

        let removal = plan.removal(for: report.exact, checkingDisk: true)
        #expect(removal.requests.map(\.title) == ["report copy.pdf"])
        #expect(removal.skipped.count == 1)
    }

    @Test func aFolderThatBecameALinkToTheKeptCopyIsLeftAlone() async throws {
        let f = try fixture()
        defer { f.remove() }
        try f.write("Documents/a/film.mov", bytes: 200_000, seed: 31)
        try f.write("Documents/b/film.mov", bytes: 200_000, seed: 31)
        try f.setCreated("Documents/a/film.mov", daysAgo: 9)
        let report = await scan(f)
        let plan = DuplicatePlan(sets: report.exact, keep: .oldest)
        #expect(plan.removal(for: report.exact, checkingDisk: true).requests.count == 1)

        // Now both paths lead to one file, and moving "the copy" would take the only one.
        try FileManager.default.removeItem(at: f.url("Documents/b"))
        try FileManager.default.createSymbolicLink(at: f.url("Documents/b"), withDestinationURL: f.url("Documents/a"))

        let removal = plan.removal(for: report.exact, checkingDisk: true)
        #expect(removal.requests.isEmpty)
        #expect(removal.skipped.count == 1)
    }

    @Test func copiesGoToTheTrashAndOneAlwaysStays() async throws {
        let f = try fixture()
        defer { f.remove() }
        try threeReports(f)
        let report = await scan(f)
        let plan = DuplicatePlan(sets: report.exact, keep: report.keep)
        let removal = plan.removal(for: report.exact, checkingDisk: true)
        #expect(removal.requests.allSatisfy { $0.method == .trash && $0.section == .duplicates })

        let dry = await f.context.engine.run(removal.requests, dryRun: true)
        #expect(dry.freedBytes == report.totals.foundBytes)
        #expect(FSScan.exists(f.url("Downloads/report.pdf")))

        let summary = await f.context.engine.run(removal.requests)
        let trashed = await f.context.journal.restorable()

        #expect(summary.removedItems == 2)
        #expect(summary.freedBytes == report.totals.foundBytes)
        #expect(FSScan.exists(f.url("Documents/Reports/report.pdf")))
        #expect(!FSScan.exists(f.url("Downloads/report.pdf")))
        #expect(!FSScan.exists(f.url("Desktop/report copy.pdf")))
        #expect(trashed.count == 2)

        // After the clean nothing is here twice any more.
        #expect(await scan(f).exact.isEmpty)

        for item in trashed { try await f.context.journal.putBack(item.id) }
        #expect(FSScan.exists(f.url("Downloads/report.pdf")))
    }

    // MARK: - Similar photos

    /// Not on a virtual Mac where Vision does not answer: there Sauber leaves photos out.
    @Test(.enabled(if: SimilarPhotos.works)) func findsTheSamePictureInAnotherSizeAndFormat() async throws {
        let f = try fixture()
        defer { f.remove() }
        let holiday = try #require(FilesFixture.picture(subject: 1))
        let other = try #require(FilesFixture.picture(subject: 2))
        let third = try #require(FilesFixture.picture(subject: 3))
        try f.write("Pictures/holiday.png", data: try #require(FilesFixture.encode(holiday, type: "public.png")))
        try f.write("Desktop/holiday-small.jpg", data: try #require(FilesFixture.encode(holiday, type: "public.jpeg", scale: 0.6, quality: 0.8)))
        try f.write("Documents/other.png", data: try #require(FilesFixture.encode(other, type: "public.png")))
        try f.write("Downloads/third.jpg", data: try #require(FilesFixture.encode(third, type: "public.jpeg")))
        // The same picture again, outside the four folders the search looks in.
        try f.write("Movies/holiday-again.jpg", data: try #require(FilesFixture.encode(holiday, type: "public.jpeg", scale: 0.6, quality: 0.8)))

        let report = await scan(f)

        // Vision gave no answer in time, as on some virtual Macs: then photos are left out.
        guard !SimilarPhotos.gaveUp.withLock({ $0 }) else { return }
        #expect(report.similar.count == 1)
        let set = try #require(report.similar.first)
        #expect(set.match == .similar)
        #expect(set.kind == .photo)
        #expect(Set(set.copies.map(\.displayPath)) == ["~/Pictures/holiday.png", "~/Desktop/holiday-small.jpg"])
        #expect(set.sizesDiffer)
        // Nothing is ticked for the user, and similar photos add nothing to the totals.
        let plan = DuplicatePlan(sets: report.similar, keep: report.keep)
        #expect(plan.removing.isEmpty)
        #expect(plan.removal(for: report.similar, checkingDisk: true).requests.isEmpty)
        #expect(report.photosSkipped == 0)
    }

    @Test func photosThatAreAlreadyAnExactSetAreNotListedTwice() async throws {
        let f = try fixture()
        defer { f.remove() }
        let picture = try #require(FilesFixture.picture(subject: 4))
        let data = try #require(FilesFixture.encode(picture, type: "public.png"))
        try f.write("Pictures/a.png", data: data)
        try f.write("Desktop/a copy.png", data: data)

        let report = await scan(f)

        #expect(report.exact.count == 1)
        #expect(report.similar.isEmpty)
    }

    @Test func groupsAreBuiltAroundOnePicture() {
        // Three points on a line: a and b are close, b and c are close, a and c are not.
        func point(_ x: Float) -> [Float] { [x, 0, 0, 0] }
        let step = SimilarPhotos.maximumDistance * 0.8
        let groups = SimilarPhotos.groups([point(0), point(step), point(step * 2), nil, point(10)])

        // c is near b but not near a, so it does not ride into a's group on b's back.
        #expect(groups == [[0, 1]])
        #expect(SimilarPhotos.distance(point(0), point(3)) == 3)
        #expect(SimilarPhotos.distance(point(0), [1, 2]) == .infinity)
    }

    // MARK: - Reading

    @Test func fingerprintsFollowTheContents() throws {
        let f = try fixture()
        defer { f.remove() }
        let one = FilesFixture.bytes(300_000, seed: 3)
        var two = one
        two[150_000] ^= 0xFF
        let a = try f.write("a.bin", data: one).path
        let b = try f.write("b.bin", data: two).path
        let c = try f.write("c.bin", data: one).path

        // The quick fingerprint sees only the two ends.
        #expect(FileHasher.edgeDigest(path: a, size: 300_000) == FileHasher.edgeDigest(path: b, size: 300_000))
        // The full one sees the difference in the middle.
        let full = FileHasher.fullDigest(path: a, size: 300_000)
        #expect(full != nil)
        #expect(full != FileHasher.fullDigest(path: b, size: 300_000))
        #expect(full == FileHasher.fullDigest(path: c, size: 300_000))
        // A file that is not the size the walk saw gives no fingerprint.
        #expect(FileHasher.fullDigest(path: a, size: 299_999) == nil)
        #expect(FileHasher.edgeDigest(path: a, size: 299_999) == nil)
        // Nor does a link, or a file that is not there.
        try FileManager.default.createSymbolicLink(atPath: f.url("link.bin").path, withDestinationPath: a)
        #expect(FileHasher.fullDigest(path: f.url("link.bin").path, size: 300_000) == nil)
        #expect(FileHasher.edgeDigest(path: f.url("missing.bin").path, size: 300_000) == nil)
        #expect(FileHasher.edgeCoversWholeFile(size: 131_072))
        #expect(!FileHasher.edgeCoversWholeFile(size: 131_073))
    }

    @Test func readingLeavesTheAccessTimeAlone() throws {
        let f = try fixture()
        defer { f.remove() }
        let file = try f.write("a.bin", bytes: 300_000)
        // Last read before it was last changed: the case in which macOS notes the next read.
        f.age("a.bin", openedDaysAgo: 900, changedDaysAgo: 800)
        func accessed() -> Int {
            var st = stat()
            return lstat(file.path, &st) == 0 ? st.st_atimespec.tv_sec : -1
        }
        let before = accessed()

        #expect(FileHasher.edgeDigest(path: file.path, size: 300_000) != nil)
        #expect(FileHasher.fullDigest(path: file.path, size: 300_000) != nil)
        #expect(accessed() == before)
    }

    @Test func lookingAtAFileForAPreviewLeavesNoTrace() throws {
        let f = try fixture()
        defer { f.remove() }
        let file = try f.write("a.bin", bytes: 5_000)
        f.age("a.bin", openedDaysAgo: 900, changedDaysAgo: 800)
        // Another program's read would move this file's access time, so it may not look.
        #expect(!FileFacts.canPreview(file.path))
        #expect(FileFacts.contents(file.path, limit: 5_000)?.count == 5_000)
        var st = stat()
        #expect(lstat(file.path, &st) == 0)
        #expect(st.st_atimespec.tv_sec < st.st_mtimespec.tv_sec)
        #expect(FileFacts.contents(file.path, limit: 4_999) == nil)

        // Read since it was last changed, or changed lately: a read makes no difference.
        f.age("a.bin", openedDaysAgo: 700, changedDaysAgo: 800)
        #expect(FileFacts.canPreview(file.path))
        f.age("a.bin", openedDaysAgo: 5, changedDaysAgo: 4)
        #expect(FileFacts.canPreview(file.path))
        #expect(!FileFacts.canPreview(f.url("missing.bin").path))
    }

    @Test func aStoppedScanReportsNothing() async throws {
        let f = try fixture()
        defer { f.remove() }
        try threeReports(f)
        let context = f.context

        let task = Task { await DuplicatesScanner(context: context).scan() }
        task.cancel()
        let report = await task.value

        #expect(report.exact.isEmpty)
        #expect(report.totals == .zero)
    }

    @Test func theDemoNeverLooksAtTheDisk() async {
        let report = await DuplicatesScanner(context: .demo()).scan()
        #expect(report.totals == DuplicatesReport.demo().totals)
    }
}
