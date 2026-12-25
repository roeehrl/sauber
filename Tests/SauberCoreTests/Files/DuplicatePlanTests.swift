import Foundation
import Testing
@testable import SauberCore

/// The rules for which copy stays and which go. These need no disk.
@Suite struct DuplicatePlanTests {
    private func copy(
        _ name: String, day: Double, bytes: Int64 = 1_000_000, privateBytes: Int64? = nil, cloneID: UInt64? = nil,
        hardLinks: Int = 1
    ) -> DuplicateCopy {
        let created = Date(timeIntervalSince1970: 1_700_000_000 + day * 86_400)
        return DuplicateCopy(
            path: "/h/\(name)", displayPath: "~/\(name)", created: created, modified: created, logicalBytes: bytes,
            bytes: bytes, privateBytes: privateBytes, cloneID: cloneID, hardLinks: hardLinks)
    }

    private func makeSet(_ copies: [DuplicateCopy], match: DuplicateSet.Match = .exact, id: String = "set") -> DuplicateSet {
        DuplicateSet(id: id, match: match, name: copies[0].name, kind: .of(copies[0].name), copies: copies)
    }

    private var three: DuplicateSet {
        makeSet([copy("b/file.pdf", day: 2), copy("a/file.pdf", day: 1), copy("c/file.pdf", day: 3)])
    }

    // MARK: - The copy that stays

    @Test func copiesAreListedOldestFirst() {
        #expect(three.copies.map(\.displayPath) == ["~/a/file.pdf", "~/b/file.pdf", "~/c/file.pdf"])
    }

    @Test func theRulePicksTheOldestOrTheNewest() {
        #expect(three.keeper(.oldest)?.displayPath == "~/a/file.pdf")
        #expect(three.keeper(.newest)?.displayPath == "~/c/file.pdf")
        // Copies made at the same moment: the choice is the same every time.
        let twins = makeSet([copy("z.pdf", day: 1), copy("m.pdf", day: 1)])
        #expect(twins.keeper(.oldest)?.name == "m.pdf")
        #expect(twins.keeper(.newest)?.name == "m.pdf")
    }

    @Test func theProposalRemovesEveryCopyButTheKeptOne() {
        let plan = DuplicatePlan(sets: [three], keep: .oldest)

        #expect(plan.keptID(in: three) == "/h/a/file.pdf")
        #expect(plan.removals(in: three).map(\.displayPath) == ["~/b/file.pdf", "~/c/file.pdf"])
        #expect(plan.coverage(of: three) == .all)
        #expect(plan.frees(three) == 2_000_000)
        #expect(plan.potentialFrees(three) == 2_000_000)
        #expect(plan.selection(in: [three]).copies == 2)
        #expect(plan.selection(in: [three]).bytes == 2_000_000)
    }

    @Test func similarPhotosStartWithNothingTicked() {
        let photos = makeSet([copy("a.heic", day: 1, bytes: 4_000_000), copy("b.heic", day: 2, bytes: 3_000_000)], match: .similar)
        var plan = DuplicatePlan(sets: [photos], keep: .oldest)

        #expect(plan.removing.isEmpty)
        #expect(plan.coverage(of: photos) == .none)
        #expect(plan.potentialFrees(photos) == 3_000_000)
        #expect(photos.eachBytes == 4_000_000)
        #expect(photos.sizesDiffer)

        // Ticking the set takes every photo but the kept one.
        plan.setRemoving(true, in: photos)
        #expect(plan.removals(in: photos).map(\.name) == ["b.heic"])
    }

    // MARK: - One copy always stays

    @Test func tickingTheKeptCopyHandsItsRoleOn() {
        var plan = DuplicatePlan(sets: [three], keep: .oldest)
        let kept = three.copies[0]

        // Every other copy is ticked, so the first of them takes over and stays.
        plan.toggle(kept, in: three)
        #expect(plan.keptID(in: three) == "/h/b/file.pdf")
        #expect(plan.removals(in: three).map(\.displayPath) == ["~/a/file.pdf", "~/c/file.pdf"])

        // With an unticked copy around, that one takes over.
        var other = DuplicatePlan(sets: [three], keep: .oldest)
        other.toggle(three.copies[2], in: three)
        other.toggle(kept, in: three)
        #expect(other.keptID(in: three) == "/h/c/file.pdf")
        #expect(other.removals(in: three).map(\.displayPath) == ["~/a/file.pdf", "~/b/file.pdf"])
    }

    @Test func noSequenceOfTicksRemovesEveryCopy() {
        let sets = [three, makeSet([copy("x.mov", day: 1), copy("y.mov", day: 2)], id: "pair")]
        var plan = DuplicatePlan(sets: sets, keep: .newest)
        var state: UInt64 = 42
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        for _ in 0..<2_000 {
            let set = sets[next(sets.count)]
            switch next(5) {
            case 0: plan.swap(in: set)
            case 1: plan.setRemoving(next(2) == 0, in: set)
            case 2: plan.reset(set, keep: next(2) == 0 ? .oldest : .newest)
            default: plan.toggle(set.copies[next(set.copies.count)], in: set)
            }
            for set in sets {
                let going = plan.removals(in: set)
                let keptID = plan.keptID(in: set)
                #expect(going.count < set.copies.count)
                #expect(!going.contains { $0.id == keptID })
            }
            let requests = plan.removal(for: sets, checkingDisk: false).requests
            for set in sets {
                let paths = Set(requests.flatMap(\.paths).map(\.path))
                #expect(set.copies.contains { !paths.contains($0.path) })
            }
        }
    }

    @Test func swapMovesTheKeptCopyAlong() {
        var plan = DuplicatePlan(sets: [three], keep: .oldest)

        plan.swap(in: three)
        #expect(plan.keptID(in: three) == "/h/b/file.pdf")
        // The copy that stayed until now goes in the place of the one that stays now.
        #expect(plan.removals(in: three).map(\.displayPath) == ["~/a/file.pdf", "~/c/file.pdf"])

        plan.swap(in: three)
        plan.swap(in: three)
        #expect(plan.keptID(in: three) == "/h/a/file.pdf")

        // With nothing ticked, a swap ticks nothing.
        var empty = DuplicatePlan(sets: [three], keep: .oldest)
        empty.setRemoving(false, in: three)
        empty.swap(in: three)
        #expect(empty.keptID(in: three) == "/h/b/file.pdf")
        #expect(empty.removing.isEmpty)
    }

    @Test func clearingAndTickingAWholeSet() {
        var plan = DuplicatePlan(sets: [three], keep: .oldest)

        plan.setRemoving(false, in: three)
        #expect(plan.coverage(of: three) == .none)
        #expect(plan.frees(three) == 0)

        plan.toggle(three.copies[1], in: three)
        #expect(plan.coverage(of: three) == .some)

        plan.setRemoving(true, in: three)
        #expect(plan.coverage(of: three) == .all)
    }

    // MARK: - What removing frees

    @Test func aCloneOfTheKeptCopyFreesNothingAndIsNotTicked() {
        let kept = copy("kept.mov", day: 1, bytes: 5_000_000, privateBytes: 0, cloneID: 7)
        let clone = copy("clone.mov", day: 2, bytes: 5_000_000, privateBytes: 0, cloneID: 7)
        let separate = copy("separate.mov", day: 3, bytes: 5_000_000)
        let movies = makeSet([kept, clone, separate])
        let plan = DuplicatePlan(sets: [movies], keep: .oldest)

        #expect(plan.removals(in: movies).map(\.name) == ["separate.mov"])
        #expect(plan.frees(movies) == 5_000_000)
        #expect(movies.frees(removing: [clone.id]) == 0)
        #expect(movies.frees(removing: [clone.id, separate.id]) == 5_000_000)
        #expect(movies.hasSharedStorage)
    }

    @Test func aWholeCloneFamilyFreesItsBlocksOnce() {
        let kept = copy("kept.mov", day: 1, bytes: 5_000_000)
        let a = copy("a.mov", day: 2, bytes: 5_000_000, privateBytes: 0, cloneID: 9)
        let b = copy("b.mov", day: 3, bytes: 5_000_000, privateBytes: 0, cloneID: 9)
        let movies = makeSet([kept, a, b])
        let plan = DuplicatePlan(sets: [movies], keep: .oldest)

        // Neither clone is a clone of the kept copy, so both are ticked.
        #expect(plan.removals(in: movies).map(\.name) == ["a.mov", "b.mov"])
        #expect(plan.frees(movies) == 5_000_000)
        #expect(movies.frees(removing: [a.id]) == 0)
    }

    @Test func aCloneWithAPartnerOutsideTheSetFreesOnlyWhatIsItsOwn() {
        // It shares blocks with a file the scan did not see: only its own part comes back.
        let kept = copy("kept.bin", day: 1, bytes: 8_000_000)
        let shared = copy("shared.bin", day: 2, bytes: 8_000_000, privateBytes: 1_000_000, cloneID: 11)
        let files = makeSet([kept, shared])

        #expect(files.frees(removing: [shared.id]) == 1_000_000)
    }

    @Test func aFileWithAnotherNameElsewhereFreesNothing() {
        let kept = copy("kept.wav", day: 1)
        let linked = copy("linked.wav", day: 2, hardLinks: 2)
        let audio = makeSet([kept, linked])
        var plan = DuplicatePlan(sets: [audio], keep: .oldest)

        #expect(plan.removing.isEmpty)
        #expect(plan.potentialFrees(audio) == 0)

        // The user can still tick it. It is their file to tidy away.
        plan.setRemoving(true, in: audio)
        #expect(plan.removals(in: audio).map(\.name) == ["linked.wav"])
        #expect(plan.frees(audio) == 0)
    }

    @Test func aCopyThatIsPartOfAProjectIsOnlyTickedByTheUser() {
        var inProject = copy("code/logo.png", day: 2)
        inProject.partOf = "a code project"
        let logos = makeSet([copy("logo.png", day: 1), inProject])
        var plan = DuplicatePlan(sets: [logos], keep: .oldest)
        #expect(plan.removing.isEmpty)
        #expect(plan.potentialFrees(logos) == 1_000_000)
        #expect(DuplicatesReport.found(exact: [logos], similar: [], keep: .oldest).headline
            == "1 set of identical files, nothing selected")

        // What stands for many sets at once takes only what is proposed.
        plan.markProposed(in: logos)
        #expect(plan.removing.isEmpty)
        // Ticking the set itself is the user's own decision.
        plan.setRemoving(true, in: logos)
        #expect(plan.removals(in: logos).map(\.path) == ["/h/code/logo.png"])
    }

    // MARK: - Requests

    @Test func requestsSendMarkedCopiesToTheTrash() {
        let plan = DuplicatePlan(sets: [three], keep: .oldest)
        let removal = plan.removal(for: [three], checkingDisk: false)

        #expect(removal.skipped.isEmpty)
        #expect(removal.requests.map(\.title) == ["file.pdf", "file.pdf"])
        #expect(removal.requests.flatMap(\.paths).map(\.path) == ["/h/b/file.pdf", "/h/c/file.pdf"])
        #expect(removal.requests.allSatisfy { $0.method == .trash && $0.section == .duplicates })
        #expect(Set(removal.requests.map(\.id)).count == 2)
    }

    @Test func aCopyThatIsNotOnDiskAsScannedIsNeverRemoved() {
        // These paths do not exist, so with the disk check nothing may be asked for.
        let plan = DuplicatePlan(sets: [three], keep: .oldest)
        let removal = plan.removal(for: [three], checkingDisk: true)

        #expect(removal.requests.isEmpty)
        #expect(removal.skipped.count == 1)
    }

    @Test func pruningForgetsWhatIsGone() {
        var plan = DuplicatePlan(sets: [three], keep: .oldest)
        var smaller = three
        smaller.copies.removeLast()

        plan.prune(to: [smaller])
        #expect(plan.removing == ["/h/b/file.pdf"])

        plan.prune(to: [])
        #expect(plan.removing.isEmpty)
        #expect(plan.kept.isEmpty)
    }

    // MARK: - The report

    @Test func totalsAreWhatTheProposalFrees() {
        let pair = makeSet([copy("x.mov", day: 1, bytes: 3_000_000), copy("y.mov", day: 2, bytes: 3_000_000)], id: "pair")
        let photos = makeSet([copy("p.heic", day: 1), copy("q.heic", day: 2)], match: .similar, id: "photos")
        var report = DuplicatesReport.found(exact: [three, pair], similar: [photos], keep: .oldest)

        #expect(report.totals == SectionTotals(foundBytes: 5_000_000, safeBytes: 0, reviewBytes: 5_000_000, items: 3))
        #expect(report.headline == "3 copies in 2 sets")
        #expect(report.exactFiles == 5)
        #expect(report.similarPhotos == 2)

        // After two copies went to the Trash, the pair is no longer a set.
        report.remove(copies: ["/h/y.mov", "/h/c/file.pdf"], keep: .oldest)
        #expect(report.exact.map(\.id) == ["set"])
        #expect(report.exact.first?.copies.count == 2)
        #expect(report.totals.items == 1)
        #expect(report.headline == "1 copy in 1 set")
        #expect(report.similar.count == 1)

        #expect(DuplicatesReport.found(exact: [], similar: [], keep: .oldest).headline == "No identical files found")
    }

    // MARK: - The mockup's data

    @Test func demoIsTheMockup() {
        let report = DuplicatesReport.demo()

        #expect(report.exact.count == 87)
        #expect(report.exactFiles == 212)
        #expect(report.totals.items == 125)
        #expect(report.headline == "125 copies in 87 sets")
        #expect(ByteFormat.string(report.totals.foundBytes) == "3.1 GB")
        #expect(report.totals.safeBytes == 0)
        #expect(report.totals.reviewBytes == report.totals.foundBytes)
        #expect(report.similar.count == 12)

        // The nine sets the mockup names, in its order, with its figures.
        let plan = DuplicatePlan(sets: report.exact, keep: .oldest)
        let named = report.exact.prefix(9)
        #expect(named.map(\.name) == [
            "design-review.mov", "dataset-2025.parquet", "node-v24.2.0.pkg", "site-photos-march.zip",
            "brand-assets.sketch", "quarterly-report.pdf", "onboarding-deck.key", "IMG_4821.HEIC",
            "invoice-template.docx",
        ])
        #expect(named.map(\.kindTitle) == [
            "Video", "Data", "Installer", "Archive", "Design file", "PDF", "Presentation", "Photo", "Document",
        ])
        #expect(named.map(\.copies.count) == [2, 2, 3, 2, 4, 5, 2, 3, 6])
        #expect(named.map(\.eachBytes) == [
            412_000_000, 388_000_000, 82_000_000, 151_000_000, 44_000_000, 18_000_000, 38_000_000, 6_100_000, 1_200_000,
        ])
        #expect(named.map { plan.potentialFrees($0) } == [
            412_000_000, 388_000_000, 164_000_000, 151_000_000, 132_000_000, 72_000_000, 38_000_000, 12_200_000, 6_000_000,
        ])

        // "78 more sets · 1.7 GB"
        let more = report.exact.dropFirst(9)
        #expect(more.count == 78)
        #expect(more.reduce(Int64(0)) { $0 + plan.potentialFrees($1) } == 1_700_000_000)

        // The set the mockup's inspector shows.
        let first = report.exact[0]
        #expect(first.detail == "1 min 52 s")
        #expect(first.copies.map(\.displayPath) == ["~/Documents/Reviews/design-review.mov", "~/Downloads/design-review.mov"])
        #expect(plan.keptID(in: first) == first.copies[0].id)
        #expect(first.copies[1].created.timeIntervalSince(first.copies[0].created) == 7_200)

        // Every copy has its own path, so a tick never means two files.
        let paths = report.exact.flatMap { $0.copies.map(\.path) }
        #expect(Set(paths).count == paths.count)
        // Similar photos: nothing ticked.
        #expect(DuplicatePlan(sets: report.similar, keep: .oldest).removing.isEmpty)
    }
}
