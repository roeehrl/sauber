import Foundation
import Testing
@testable import SauberCore

/// A disk mounted inside a folder that is cleaned. Mounting one for a test would change the
/// Mac, so every path with "/Disk" in it passes for another volume.
@Suite struct MountedVolumeTests {
    private func env(_ h: TestHome, tools: [URL] = []) -> SystemEnvironment {
        var env = h.context(tools: tools).env
        env.volume = { path, device in "\(path)/".contains("/Disk/") ? device &+ 1 : device }
        return env
    }

    private func engine(_ h: TestHome, tools: [URL] = []) -> CleanEngine {
        CleanEngine(
            env: env(h, tools: tools), journal: TrashJournal(file: nil), log: ActivityLog(directory: nil),
            moveToTrash: CleanEngine.fixtureTrash(home: h.home))
    }

    private func request(_ path: URL, _ method: CleanMethod) -> CleanRequest {
        CleanRequest(id: "r", section: .systemJunk, title: "r", paths: [path], method: method)
    }

    @Test func aFolderADiskIsMountedOnIsRefused() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/Disk/sub/a.bin")
        try h.file("Library/Caches/other/a.bin")
        let safety = PathSafety(env: env(h))
        for method in [CleanMethod.delete, .deleteContents, .trash] {
            #expect(throws: SafetyError.anotherVolume(h.url("Library/Caches/Disk").path)) {
                try safety.check(h.url("Library/Caches/Disk"), method: method)
            }
            // The same further down on that disk.
            #expect(!safety.isSafe(h.url("Library/Caches/Disk/sub"), method: method))
            #expect(safety.isSafe(h.url("Library/Caches/other"), method: method))
        }
        #expect(!safety.isSafe(try h.folder("/Applications/Disk/Example.app").deletingLastPathComponent(), method: .trash))
    }

    @Test(arguments: [CleanMethod.delete, .deleteContents, .trash])
    func whatIsOnAMountedDiskStays(method: CleanMethod) async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/Disk/keep.bin")
        let summary = await engine(h).run([request(h.url("Library/Caches/Disk"), method)])
        #expect(h.exists("Library/Caches/Disk/keep.bin"))
        #expect(summary.removedItems == 0)
        #expect(summary.outcomes.first?.failures.first?.contains("another disk") == true)
    }

    @Test func emptyingAFolderLeavesTheDiskMountedInItAndTheFolderAroundIt() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/tool/Disk/keep.bin")
        try h.file("Library/Caches/tool/deep/er/Disk/keep.bin")
        try h.file("Library/Caches/tool/a.bin")
        let summary = await engine(h).run([request(h.url("Library/Caches/tool"), .deleteContents)])
        #expect(h.exists("Library/Caches/tool/Disk/keep.bin"))
        #expect(h.exists("Library/Caches/tool/deep/er/Disk/keep.bin"))
        #expect(!h.exists("Library/Caches/tool/a.bin"))
        let failures = try #require(summary.outcomes.first?.failures)
        #expect(failures.count == 2)
        #expect(failures.contains {
            $0 == "~/Library/Caches/tool/deep: left alone, another disk is mounted in it at ~/Library/Caches/tool/deep/er/Disk"
        })
    }

    @Test(arguments: [CleanMethod.delete, .trash])
    func aFolderWithADiskMountedInItIsNotRemoved(method: CleanMethod) async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Caches/tool/mnt/Disk/keep.bin")
        let target = request(h.url("Library/Caches/tool"), method)
        // A dry run says the same as the real one.
        for dryRun in [true, false] {
            let summary = await engine(h).run([target], dryRun: dryRun)
            #expect(h.exists("Library/Caches/tool/mnt/Disk/keep.bin"))
            #expect(summary.removedItems == 0)
            #expect(summary.outcomes.first?.failures.count == 1)
        }
    }

    @Test func emptyingTheTrashLeavesADiskMountedInIt() async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file(".Trash/Disk/keep.bin")
        try h.file(".Trash/old.iso")
        let summary = await engine(h).run([request(h.url(".Trash"), .deleteContents)])
        #expect(h.exists(".Trash/Disk/keep.bin"))
        #expect(!h.exists(".Trash/old.iso"))
        #expect(summary.outcomes.first?.failures.count == 1)
    }

    @Test(arguments: ["Library/Caches/go-build/Disk", "Library/Caches/Disk"])
    func aToolIsNotRunOnAFolderWithAMountedDisk(place: String) async throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file(place + "/keep.bin")
        let folder = place.hasPrefix("Library/Caches/go-build") ? "Library/Caches/go-build" : place
        try h.script("/bin/go", "rm -rf '\(h.url(folder).path)'")
        let summary = await engine(h, tools: [h.url("/bin")]).run([
            request(h.url(folder), .command(tool: "go", arguments: ["clean", "-cache"]))
        ])
        #expect(h.exists(place + "/keep.bin"))
        #expect(summary.outcomes.first?.skipped == "Another disk is mounted in it")
    }

    @Test func aSurveyNamesTheMountsAndDoesNotCountThem() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("data/a.bin", bytes: 10_000)
        try h.file("data/sub/Disk/big.bin", bytes: 500_000)
        let survey = FSScan.survey(h.url("data"), volume: env(h).volume)
        #expect(survey.mounts == [h.url("data/sub/Disk").path])
        #expect(survey.size.logicalBytes == 10_000)
        #expect(FSScan.survey(h.url("data")).mounts.isEmpty)
    }

    @Test func aRealMountIsSeen() {
        // "/dev" is a volume of its own on every Mac.
        let env = SystemEnvironment(home: URL(fileURLWithPath: "/"))
        #expect(env.volume(of: URL(fileURLWithPath: "/dev")) != env.volume(of: URL(fileURLWithPath: "/")))
        #expect(env.volume(of: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")) == nil)
    }
}
