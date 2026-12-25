import Foundation
import Testing
@testable import SauberCore

@Suite struct FSScanTests {
    @Test func measureAddsUpFilesAndFolders() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("data/a.bin", bytes: 10_000)
        try h.file("data/sub/b.bin", bytes: 20_000)
        let m = FSScan.measure(h.url("data"))
        #expect(m.files == 2)
        #expect(m.folders == 1)
        #expect(m.logicalBytes == 30_000)
        #expect(m.bytes >= 30_000)
    }

    @Test func aHardLinkedFileIsCountedOnce() throws {
        let h = try TestHome()
        defer { h.remove() }
        let a = try h.file("data/a.bin", bytes: 50_000)
        try FileManager.default.linkItem(at: a, to: h.url("data/b.bin"))
        let m = FSScan.measure(h.url("data"))
        #expect(m.files == 1)
        #expect(m.logicalBytes == 50_000)
    }

    @Test func symlinksAreNotFollowed() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("/elsewhere/big.bin", bytes: 500_000)
        try h.folder("data")
        try FileManager.default.createSymbolicLink(at: h.url("data/link"), withDestinationURL: h.url("/elsewhere"))
        #expect(FSScan.measure(h.url("data")).logicalBytes < 500_000)
    }

    @Test func skipChildrenLeavesAFolderUnvisited() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("proj/node_modules/x/index.js")
        try h.file("proj/src/main.js")
        var seen: [String] = []
        FSScan.walk(h.url("proj")) { e in
            seen.append(e.name)
            return e.name == "node_modules" ? .skipChildren : .proceed
        }
        #expect(seen.contains("main.js"))
        #expect(!seen.contains("index.js"))
    }

    @Test func aMissingPathMeasuresAsNothing() {
        #expect(FSScan.measure(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")).bytes == 0)
    }
}

@Suite struct SystemEnvironmentTests {
    @Test func pathsExpandBelowHomeAndRoot() throws {
        let h = try TestHome()
        defer { h.remove() }
        let env = h.env
        #expect(env.expand("~/Library/Caches").path == h.home.path + "/Library/Caches")
        #expect(env.expand("/Library/Caches").path == h.root.path + "/Library/Caches")
        #expect(env.display(h.url("Library/Caches")) == "~/Library/Caches")
        #expect(env.display(h.url("/Applications/X.app")) == "/Applications/X.app")
    }

    @Test func toolsAreFoundOnlyInTheListedFolders() {
        let env = SystemEnvironment(home: URL(fileURLWithPath: "/tmp"), toolDirectories: [URL(fileURLWithPath: "/bin")])
        #expect(env.tool("ls")?.path == "/bin/ls")
        #expect(env.tool("definitely-not-a-tool") == nil)
        #expect(env.tool("../bin/ls") == nil)
    }
}

@Suite struct SettingsStoreTests {
    @Test func defaultsWhenThereIsNoFile() {
        let store = SettingsStore(file: nil)
        #expect(store.value == SauberSettings())
        #expect(store.value.updateCheck == .unanswered)
        #expect(store.value.cacheRemoval == .delete)
    }

    @Test func changesAreSavedAndReadBack() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sauber-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("settings.json")
        SettingsStore(file: file).update {
            $0.weeklyScan = true
            $0.exclusions = ["~/Projects/keep"]
            $0.updateCheck = .on
        }
        let again = SettingsStore(file: file).value
        #expect(again.weeklyScan)
        #expect(again.exclusions == ["~/Projects/keep"])
        #expect(again.updateCheck == .on)
    }

    @Test func anOldFileWithMissingAndUnknownKeysStillLoads() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sauber-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("settings.json")
        try Data(#"{"weeklyScan": true, "aSettingFromTheFuture": 7}"#.utf8).write(to: file)
        let s = SettingsStore(file: file).value
        #expect(s.weeklyScan)
        #expect(s.logRetentionDays == 30)
    }

    @Test func aBrokenFileFallsBackToDefaults() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sauber-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("settings.json")
        try Data("not json".utf8).write(to: file)
        #expect(SettingsStore(file: file).value == SauberSettings())
    }
}

@Suite struct RecordsTests {
    @Test func theLogKeepsEntriesNewestFirstAndPrunesOldOnes() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sauber-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = ActivityLog(directory: dir)
        let now = Date()
        await log.record(ActivityEntry(date: now.addingTimeInterval(-40 * 86_400), kind: .clean, title: "Old", result: ""))
        await log.record(ActivityEntry(date: now.addingTimeInterval(-3600), kind: .scan, title: "Scan", result: "1 GB"))
        await log.record(ActivityEntry(date: now, kind: .maintenance, title: "Verify startup disk", result: "No errors"))
        #expect(await log.entries().map(\.title) == ["Verify startup disk", "Scan", "Old"])
        await log.prune(olderThanDays: 30, now: now)
        #expect(await log.entries().map(\.title) == ["Verify startup disk", "Scan"])
        // A second log on the same folder reads what the first wrote.
        #expect(await ActivityLog(directory: dir).entries().count == 2)
    }

    @Test func putBackRefusesToOverwrite() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let original = h.url("Downloads/a.txt")
        let trashed = try h.file(".Trash/a.txt")
        let journal = TrashJournal(file: nil)
        await journal.record(original: original, trashed: trashed, bytes: 10)
        try h.file("Downloads/a.txt")
        let id = await journal.restorable()[0].id
        await #expect(throws: TrashJournal.PutBackError.self) { try await journal.putBack(id) }
        #expect(h.exists(".Trash/a.txt"))
    }

    @Test func whatLeftTheTrashIsForgotten() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let journal = TrashJournal(file: nil)
        await journal.record(original: h.url("Downloads/gone.txt"), trashed: h.url(".Trash/gone.txt"), bytes: 10)
        #expect(await journal.restorable().isEmpty)
    }
}

@Suite struct VersionAndVolumeTests {
    @Test func theDemoDiskIsTheOneInTheMockups() {
        let v = VolumeInfo.demo
        #expect(ByteFormat.string(v.totalBytes) == "994.7 GB")
        #expect(ByteFormat.string(v.freeBytes) == "194.8 GB")
        #expect(ByteFormat.string(v.usedBytes) == "799.9 GB")
    }

    @Test func aBuildOutsideTheAppHasNoReleaseKey() {
        #expect(AppInfo.releasePublicKey == nil)
        #expect(AppInfo.version == "0.0.0-dev")
    }
}
