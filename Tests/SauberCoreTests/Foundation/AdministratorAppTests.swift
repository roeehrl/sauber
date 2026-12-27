import Foundation
import Synchronization
import Testing
@testable import SauberCore

/// An app this account may not move: the engine asks the helper tool, and only for an app.
@Suite struct AdministratorAppTests {
    private struct Refused: Error {}

    /// An engine whose own Trash refuses everything, as macOS does for an app of the
    /// administrator, and whose helper moves what it is given into the stand-in Trash.
    private func engine(_ h: TestHome, asked: Asked, helper: Bool = true, fails: Bool = false) -> CleanEngine {
        let context = h.context()
        let trash = CleanEngine.fixtureTrash(home: h.home)
        let viaHelper: @Sendable (URL) async throws -> URL = { url in
            asked.add(url.lastPathComponent)
            if fails { throw HelperError.unavailable("The helper tool is not installed") }
            _ = chmod(url.path, 0o755)
            return try trash(url)
        }
        return CleanEngine(
            env: context.env, journal: context.journal, log: context.log,
            moveToTrash: { _ in throw Refused() },
            trashApplication: helper ? viaHelper : nil,
            exclusions: { [] })
    }

    private func lockedApp(_ h: TestHome, _ name: String) throws -> URL {
        try h.file("Applications/\(name)/Contents/MacOS/tool")
        let url = h.url("Applications/\(name)")
        #expect(chmod(url.path, 0o555) == 0)
        return url
    }

    @Test func anAppThisAccountMayNotMoveGoesThroughTheHelper() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let asked = Asked()
        let url = try lockedApp(h, "Editor.app")
        let request = CleanRequest(
            id: "editor#bundle", section: .applications, title: "Editor", paths: [url], method: .trash, isApplication: true)
        let engine = engine(h, asked: asked)
        let summary = await engine.run([request])
        #expect(asked.names == ["Editor.app"])
        #expect(summary.outcomes.first?.failures.isEmpty == true && summary.removedItems > 0)
        #expect(!FSScan.exists(url))
        // It is noted for putting back, like everything else that goes to the Trash.
        #expect(await engine.journal.restorable().count == 1)
    }

    @Test func nothingButAnAppIsEverHandedToTheHelper() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let asked = Asked()
        let url = try lockedApp(h, "Editor.app")
        defer { _ = chmod(url.path, 0o755) }
        let request = CleanRequest(id: "r", section: .largeFiles, title: "r", paths: [url], method: .trash)
        let summary = await engine(h, asked: asked).run([request])
        #expect(asked.names.isEmpty)
        #expect(summary.outcomes.first?.failures.count == 1)
        #expect(FSScan.exists(url))
    }

    @Test func anAppThisAccountMayMoveIsNotHandedToTheHelper() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let asked = Asked()
        try h.file("Applications/Mine.app/Contents/MacOS/tool")
        let url = h.url("Applications/Mine.app")
        let request = CleanRequest(id: "r", section: .applications, title: "Mine", paths: [url], method: .trash, isApplication: true)
        // Its own Trash failed for another reason: that is reported, not worked around.
        let summary = await engine(h, asked: asked).run([request])
        #expect(asked.names.isEmpty)
        #expect(summary.outcomes.first?.failures.count == 1 && FSScan.exists(url))
    }

    @Test func aHelperThatIsNotThereLeavesTheAppAndSaysSo() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let asked = Asked()
        let url = try lockedApp(h, "Editor.app")
        defer { _ = chmod(url.path, 0o755) }
        let request = CleanRequest(id: "r", section: .applications, title: "Editor", paths: [url], method: .trash, isApplication: true)
        let summary = await engine(h, asked: asked, fails: true).run([request])
        #expect(FSScan.exists(url))
        #expect(summary.outcomes.first?.failures.first?.contains("The helper tool is not installed") == true)
        // With no helper in this copy at all, the first refusal stands.
        let none = await engine(h, asked: asked, helper: false).run([request])
        #expect(none.outcomes.first?.failures.count == 1 && FSScan.exists(url))
    }

    @Test func theReasonNamesWhatToDoAboutTheHelper() {
        let app = InstalledApp(
            id: "/Applications/Editor.app", name: "Editor", bundleID: "com.vendor.editor", version: "1.0", vendor: "Vendor",
            url: URL(fileURLWithPath: "/Applications/Editor.app"), parts: [])
        let outcome = CleanOutcome(id: "x", section: .applications, title: "Editor", failures: ["~/x: no"])
        #expect(ApplicationsCleaner.explain(outcome, app: app, helper: .notInstalled).contains("install it in Settings, General"))
        #expect(ApplicationsCleaner.explain(outcome, app: app, helper: .needsApproval).contains("Login Items"))
        #expect(ApplicationsCleaner.explain(outcome, app: app, helper: .installed).contains("could not move it"))
        #expect(ApplicationsCleaner.explain(outcome, app: app, helper: .unavailable).contains("Finder"))
        for status in [HelperStatus.notInstalled, .needsApproval, .installed, .unavailable] {
            #expect(ApplicationsCleaner.explain(outcome, app: app, helper: status).hasSuffix("Nothing of it was removed."))
        }
    }
}

/// What the stand-in helper was asked to move.
private final class Asked: Sendable {
    private let list = Mutex<[String]>([])

    func add(_ name: String) { list.withLock { $0.append(name) } }

    var names: [String] { list.withLock { $0 } }
}
