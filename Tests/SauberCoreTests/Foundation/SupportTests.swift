import Foundation
import Synchronization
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

    @Test(arguments: ["/a/b/c.txt", "/a/Ünïcode 名.txt", "/a", "/", "plain", "/a/.hidden", "/a/b c/d e"])
    func theLastNameIsWhatFoundationSays(path: String) {
        #expect(FSScan.lastName(path) == (path as NSString).lastPathComponent)
    }

    @Test func temporaryMemoryIsGivenBackDuringAWalk() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.folder("data")
        let files = FSScan.entriesPerPool + 50
        for i in 0..<files {
            FileManager.default.createFile(atPath: h.url("data/\(i)").path, contents: nil)
        }
        // One object per entry that only goes when its autorelease pool ends.
        var made = 0, most = 0
        let alive = Alive()
        FSScan.walk(h.url("data")) { _ in
            _ = Unmanaged.passRetained(Temporary(alive)).autorelease()
            made += 1
            most = max(most, alive.count)
            return .proceed
        }
        #expect(made == files + 1)
        #expect(most <= FSScan.entriesPerPool)
    }

    @Test func aMissingPathMeasuresAsNothing() {
        #expect(FSScan.measure(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")).bytes == 0)
    }
}

private final class Alive {
    var count = 0
}

private final class Temporary: NSObject {
    private let alive: Alive

    init(_ alive: Alive) {
        self.alive = alive
        alive.count += 1
    }

    deinit { alive.count -= 1 }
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

    /// A settings file with the given text, in a folder of its own.
    private func file(_ text: String) throws -> (dir: URL, file: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sauber-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("settings.json")
        try Data(text.utf8).write(to: file)
        return (dir, file)
    }

    private func names(in dir: URL) -> [String] {
        FSScan.children(dir).map(\.lastPathComponent).sorted()
    }

    @Test func aBadValueOnlyResetsThatSetting() throws {
        let (dir, file) = try file(#"""
            {"exclusions": ["~/Projects/keep"], "weeklyScan": true, "logRetentionDays": "ten",
             "appearance": "aLookFromTheFuture", "hasFinishedFirstRun": true, "afterScheduledScan": "cleanSafe"}
            """#)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(file: file)
        #expect(store.value.exclusions == ["~/Projects/keep"])
        #expect(store.value.weeklyScan)
        #expect(store.value.hasFinishedFirstRun)
        #expect(store.value.afterScheduledScan == .cleanSafe)
        #expect(store.value.logRetentionDays == 30)
        #expect(store.value.appearance == .system)
        #expect(!store.lostExclusions)
        #expect(store.isTrustworthy)
        store.update { $0.units = .decimal }
        #expect(SettingsStore(file: file).value.exclusions == ["~/Projects/keep"])
        #expect(names(in: dir) == ["settings.json"])
    }

    @Test func aFileThatCannotBeReadIsKeptBesideTheNewOne() throws {
        let broken = #"{"exclusions": ["~/Projects/keep"], "weeklyScan": tru"#
        let (dir, file) = try file(broken)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(file: file)
        #expect(store.lostExclusions)
        #expect(!store.isTrustworthy)
        // Reading alone changes nothing.
        #expect(names(in: dir) == ["settings.json"])

        store.update { $0.weeklyScan = true }
        #expect(names(in: dir) == ["settings.json", "settings.json.broken"])
        #expect(try String(contentsOf: dir.appendingPathComponent("settings.json.broken"), encoding: .utf8) == broken)
        store.update { $0.weeklyScan = false }
        #expect(names(in: dir) == ["settings.json", "settings.json.broken"])

        // A second broken file does not take the place of the first.
        try Data("not json".utf8).write(to: file)
        SettingsStore(file: file).update { $0.weeklyScan = true }
        #expect(names(in: dir) == ["settings.json", "settings.json.broken", "settings.json.broken-2"])
        #expect(try String(contentsOf: dir.appendingPathComponent("settings.json.broken"), encoding: .utf8) == broken)
    }

    @Test func lostExclusionsAreRememberedUntilTheUserSetsThem() throws {
        let (dir, file) = try file("not json")
        defer { try? FileManager.default.removeItem(at: dir) }
        SettingsStore(file: file).update {
            $0.weeklyScan = true
            $0.afterScheduledScan = .cleanSafe
        }
        // Another setting was saved, but the list is still gone, also for the next process.
        let next = SettingsStore(file: file)
        #expect(next.value.weeklyScan)
        #expect(next.lostExclusions)
        #expect(next.value.afterScheduledScan == .reportOnly)
        next.update { $0.exclusions = ["~/Projects/keep"] }
        #expect(!next.lostExclusions)
        #expect(!SettingsStore(file: file).lostExclusions)
    }

    @Test func theUserCanSayThatNothingIsExcluded() throws {
        let (dir, file) = try file("[]")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(file: file)
        #expect(store.lostExclusions)
        store.confirmExclusions()
        #expect(store.isTrustworthy)
        #expect(SettingsStore(file: file).isTrustworthy)
    }

    @Test func whatCanBeReadOfDamagedExclusionsIsUsed() throws {
        let (dir, file) = try file(#"{"exclusions": ["~/Projects/keep", 7], "weeklyScan": true, "afterScheduledScan": "cleanSafe"}"#)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(file: file)
        #expect(store.value.exclusions == ["~/Projects/keep"])
        #expect(store.value.weeklyScan)
        #expect(store.lostExclusions)
        // A scheduled scan only reports while it is not known what to leave alone.
        #expect(store.value.afterScheduledScan == .reportOnly)
        store.update { $0.weeklyScan = false }
        #expect(names(in: dir) == ["settings.json", "settings.json.broken"])
    }

    @Test func noFileYetIsNotALoss() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sauber-none-\(UUID().uuidString)/settings.json")
        #expect(SettingsStore(file: file).isTrustworthy)
        #expect(SettingsStore(file: nil).isTrustworthy)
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

    /// Puts `count` files in the Trash and notes them in `journal`.
    private func trash(_ count: Int, _ h: TestHome, _ journal: TrashJournal, name: String = "f") async throws {
        for i in 0..<count {
            let trashed = try h.file(".Trash/\(name)\(i)", bytes: 1)
            await journal.record(original: h.url("Downloads/\(name)\(i)"), trashed: trashed, bytes: 1)
        }
    }

    private func inode(_ url: URL) -> UInt64 {
        var st = stat()
        return lstat(url.path, &st) == 0 ? UInt64(st.st_ino) : 0
    }

    @Test func notingAFileInTheJournalOnlyAddsToIt() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let file = h.url("support/journal.json")
        let journal = TrashJournal(file: file)
        try await trash(1, h, journal)
        let first = inode(file)
        let start = try Data(contentsOf: file)
        #expect(first != 0)
        try await trash(5, h, journal, name: "g")
        // The same file, longer: writing it anew would give another one.
        #expect(inode(file) == first)
        let all = try Data(contentsOf: file)
        #expect(all.starts(with: start))
        #expect(all.split(separator: UInt8(ascii: "\n")).count == 6)
        let restorable = await TrashJournal(file: file).restorable()
        #expect(restorable.map(\.trashed).map { ($0 as NSString).lastPathComponent } == ["g4", "g3", "g2", "g1", "g0", "f0"])
    }

    @Test func theJournalForgetsWhatLeftTheTrashWhenItIsNextUsed() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let file = h.url("support/journal.json")
        try await trash(3, h, TrashJournal(file: file))
        try FileManager.default.removeItem(at: h.url(".Trash/f0"))
        try FileManager.default.removeItem(at: h.url(".Trash/f1"))
        // Nobody asks what can be put back; another file is moved to the Trash.
        try await trash(1, h, TrashJournal(file: file), name: "g")
        let lines = try Data(contentsOf: file).split(separator: UInt8(ascii: "\n"))
        #expect(lines.count == 2)
    }

    @Test func aJournalFromAnEarlierVersionIsReadAndGoesOn() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let file = try h.file("support/journal.json")
        let trashed = try h.file(".Trash/old.txt")
        let old = TrashedItem(
            id: UUID(), date: Date(timeIntervalSince1970: 1_700_000_000), original: h.url("Downloads/old.txt").path,
            trashed: trashed.path, bytes: 4096)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        try e.encode([old]).write(to: file)
        let journal = TrashJournal(file: file)
        try await trash(1, h, journal)
        #expect(await journal.restorable().count == 2)
        #expect(await TrashJournal(file: file).restorable().last == old)
        try await journal.putBack(old.id)
        #expect(h.exists("Downloads/old.txt"))
        #expect(await TrashJournal(file: file).restorable().count == 1)
    }

    @Test func aLineThatWasCutOffDoesNotSpoilTheNext() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let file = h.url("support/journal.json")
        try await trash(2, h, TrashJournal(file: file))
        let whole = try Data(contentsOf: file)
        try whole.dropLast(20).write(to: file)
        try await trash(1, h, TrashJournal(file: file), name: "g")
        #expect(await TrashJournal(file: file).restorable().count == 2)
    }

    @Test func twoProcessesCanAddToTheSameJournal() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let file = h.url("support/journal.json")
        let app = TrashJournal(file: file), command = TrashJournal(file: file)
        try await trash(1, h, app, name: "a")
        try await trash(1, h, command, name: "b")
        try await trash(1, h, app, name: "c")
        #expect(await app.restorable().count == 3)
        #expect(await command.restorable().count == 3)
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

    @Test func theDiskIsReadWithWhatMacOSCanClear() {
        let home = FileManager.default.temporaryDirectory
        let v = VolumeInfo.of(home, clearable: ClearableSpace { _ in 1 << 60 })
        #expect(v.freeBytes == 1 << 60)
        #expect(v.totalBytes > 0)
        #expect(v.name == VolumeInfo.name(of: home))
    }

    /// An account that never logs in gets no answer, ever. The first question is given up on,
    /// the next ones are not even asked, and once macOS answers after all they are again.
    @Test(.timeLimit(.minutes(5))) func aSilentMacOSNeverHoldsTheDiskUp() async throws {
        let home = FileManager.default.temporaryDirectory
        let asked = Mutex(0)
        let release = DispatchSemaphore(value: 0)
        let silent = ClearableSpace { _ in
            asked.withLock { $0 += 1 }
            release.wait()
            release.signal()
            return 1 << 60
        }
        for _ in 0..<3 {
            let v = VolumeInfo.of(home, clearable: silent, limit: 0.05)
            #expect(v.freeBytes > 0 && v.freeBytes < 1 << 60, "what is free right now")
            #expect(v.totalBytes > 0)
        }
        #expect(asked.withLock { $0 } == 1)
        release.signal()
        while silent.bytes(on: home, limit: 60) == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(asked.withLock { $0 } == 2)
    }

    @Test func aBuildOutsideTheAppHasNoReleaseKey() {
        #expect(AppInfo.releasePublicKey == nil)
        #expect(AppInfo.version == "0.0.0-dev")
    }
}
