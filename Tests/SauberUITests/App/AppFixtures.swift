import Foundation
import Observation
import Synchronization
import Testing
@testable import SauberCore
@testable import SauberUI

/// A stand-in Mac in a temporary folder, for models that scan and clean. The home folder
/// has something for Developer, both a cache and a row that holds data, and for System Junk.
struct AppHome {
    let root: URL
    let home: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("sauber-app-\(UUID().uuidString)")
        home = root.appendingPathComponent("Users/you")
        try file("Library/Caches/go-build/data.bin", bytes: 12_000_000)
        try file(".claude/projects/one/session.jsonl", bytes: 2_000_000)
        try file("Library/Caches/com.example.app/data.bin", bytes: 12_000_000)
    }

    static let cache = "Library/Caches/go-build/data.bin"
    static let junk = "Library/Caches/com.example.app/data.bin"
    static let sessions = ".claude/projects/one/session.jsonl"

    /// A context whose settings already say that the first run is over.
    func context(tools: [URL] = [], helper: any PrivilegedHelper = UnavailableHelper()) -> AppContext {
        let context = AppContext.fixture(home: home, root: root, tools: tools, helper: helper)
        context.settings.update {
            $0.hasFinishedFirstRun = true
            $0.updateCheck = .off
        }
        return context
    }

    @discardableResult
    func file(_ path: String, bytes: Int, daysOld: Int = 20) throws -> URL {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-Double(daysOld) * 86_400)], ofItemAtPath: url.path)
        return url
    }

    /// A shell script that stands in for a command-line tool. Returns the folder it is in.
    func tool(_ name: String, _ script: String) throws -> URL {
        let folder = root.appendingPathComponent("tools")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return folder
    }

    func exists(_ path: String) -> Bool { FSScan.exists(home.appendingPathComponent(path)) }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

/// A disk whose free space a test sets, and how often it was read.
final class FakeDisk: Sendable {
    private let state: Mutex<(free: Int64, reads: Int)>

    init(free: Int64) { state = Mutex((free, 0)) }

    var free: Int64 {
        get { state.withLock { $0.free } }
        set { state.withLock { $0.free = newValue } }
    }
    var reads: Int { state.withLock { $0.reads } }

    @Sendable func read() -> VolumeInfo {
        state.withLock {
            $0.reads += 1
            return VolumeInfo(name: "Test HD", totalBytes: 500_000_000_000, freeBytes: $0.free)
        }
    }
}

/// Collects what would have been posted and asked.
final class NoticeLog: Sendable {
    private let state = Mutex<(posted: [ScheduledNotice], asked: Int)>(([], 0))

    var posted: [ScheduledNotice] { state.withLock { $0.posted } }
    var asked: Int { state.withLock { $0.asked } }

    /// - `allowed`: whether the user lets Sauber post notifications.
    func notifier(allowed: Bool = true) -> AppNotifier {
        AppNotifier(
            ask: { self.state.withLock { $0.asked += 1 } },
            post: { notice in
                self.state.withLock { $0.posted.append(notice) }
                return allowed
            })
    }
}

/// An installed helper that finds something in the system folders. A test can have it take
/// its time, change its version, or fall silent.
final class FakeHelper: PrivilegedHelper {
    struct State {
        var version: String?
        var isInstalled = true
        /// While this is on, a task does not come back.
        var isHeld = false
        /// It is being taken out and put back.
        var isChanging = false
        var installs = 0
        var tasks = 0
        /// A task came in while it was being taken out and put back.
        var wasDisturbed = false
    }

    static let junk: Int64 = 5_000_000
    private let state: Mutex<State>

    init(version: String? = AppInfo.version) { state = Mutex(State(version: version)) }

    var now: State { state.withLock { $0 } }
    func hold(_ on: Bool) { state.withLock { $0.isHeld = on } }

    func status() async -> HelperStatus { now.isInstalled ? .installed : .notInstalled }
    func version() async -> String? { now.version }

    func uninstall() async throws {
        state.withLock { $0.isChanging = true }
        try? await Task.sleep(for: .milliseconds(300))
    }

    func install() async throws {
        state.withLock { $0.isChanging = false; $0.version = AppInfo.version; $0.installs += 1 }
    }

    func run(_ task: HelperTask) async throws -> HelperReply {
        state.withLock {
            $0.tasks += 1
            if $0.isChanging { $0.wasDisturbed = true }
        }
        while now.isHeld { try await Task.sleep(for: .milliseconds(5)) }
        return HelperReply(ok: true, bytes: Self.junk)
    }
}

/// A section whose scan ends when the test says so.
final class FakeSection: SectionModel {
    let section = SectionID.developer
    var phase: SectionPhase = .idle
    var isWorking = false
    let totals = SectionTotals.zero
    let headline = ""
    let attention: Attention? = nil
    let sidebarBadge: String? = nil
    private(set) var scans = 0

    func scan() async {
        scans += 1
        phase = .ready
    }

    func loadDemo() {}
}

@MainActor func makeApp(
    _ context: AppContext, notices: NoticeLog = NoticeLog(), disk: FakeDisk = FakeDisk(free: 100_000_000_000),
    watchInterval: Duration = .seconds(3600)
) -> AppModel {
    AppModel(context: context, notifier: notices.notifier(), diskReader: disk.read, watchInterval: watchInterval)
}

/// Waits until something is so. A busy Mac may take its time; what never comes fails.
@MainActor func becomes(_ what: @MainActor () -> Bool) async -> Bool {
    let limit = ContinuousClock.now + .seconds(120)
    while !what() {
        guard ContinuousClock.now < limit else { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// Whether something was so at any moment while `work` ran. It is looked at whenever a
/// value it depends on is about to change, so a moment however short is not missed.
@MainActor func happens(_ what: @escaping @MainActor () -> Bool, during work: @MainActor () async -> Void) async -> Bool {
    let watch = Watch(what)
    watch.look()
    await work()
    watch.isOver = true
    return watch.seen
}

@MainActor private final class Watch {
    let what: @MainActor () -> Bool
    var seen = false
    var isOver = false

    init(_ what: @escaping @MainActor () -> Bool) { self.what = what }

    func look() {
        withObservationTracking {
            if what() { seen = true }
        } onChange: {
            // The models change on the main actor only.
            MainActor.assumeIsolated { if !self.isOver { self.look() } }
        }
    }
}
