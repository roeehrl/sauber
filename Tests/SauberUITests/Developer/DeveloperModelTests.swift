import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

/// The model behind the Developer screen, on a home folder of fixtures.
@MainActor @Suite struct DeveloperModelTests {
    /// Two caches, and a project somebody works on beside one nobody touched for months.
    private final class Home {
        let base: URL
        let home: URL

        init() throws {
            base = FileManager.default.temporaryDirectory
                .appendingPathComponent("sauber-developer-model-" + UUID().uuidString).standardizedFileURL
            home = base.appendingPathComponent("Users/you")
            try file(".cargo/registry/cache/index/serde.crate")
            try file("Library/Caches/ms-playwright/chromium-1260/program")
            for project in ["old", "active"] {
                try file("git/\(project)/package.json")
                try file("git/\(project)/node_modules/dep/index.js")
            }
            try age("git/old", days: 90)
        }

        deinit { try? FileManager.default.removeItem(at: base) }

        func url(_ path: String) -> URL { home.appendingPathComponent(path) }

        func file(_ path: String, bytes: Int = 40_000) throws {
            let url = url(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x5A, count: bytes).write(to: url)
        }

        /// Deepest first, so that dating what is in a folder does not touch the folder again.
        private func age(_ path: String, days: Double) throws {
            var all = [url(path)]
            FSScan.walk(url(path)) { entry in
                all.append(entry.url)
                return .proceed
            }
            for item in all.reversed() {
                try FileManager.default.setAttributes(
                    [.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: item.path)
            }
        }

        func exists(_ path: String) -> Bool { FSScan.exists(url(path)) }

        func context() -> AppContext { .fixture(home: home, root: base) }
    }

    private func row(_ model: DeveloperModel, _ id: String) throws -> DeveloperRow {
        try #require(model.report?.row(id))
    }

    @Test func whatWasCleanedLeavesTheFigures() async throws {
        let home = try Home()
        let model = DeveloperModel(context: home.context())
        await model.scan()
        let found = model.totals.foundBytes, selected = model.selectedBytes
        #expect(selected > 0 && found > selected)

        let summary = await model.cleanSelected(dryRun: false)
        #expect(summary.freedBytes == selected)
        #expect(!home.exists("git/old/node_modules"))
        // Nothing that is gone is counted, offered or shown any more.
        #expect(model.selectedBytes == 0)
        #expect(model.totals.foundBytes == found - selected)
        #expect(model.report?.row("packages.cargo") == nil)
        #expect(model.report?.row("build.nodeModules") != nil)
        #expect(model.isOutdated)

        // Stopping the rescan does not bring it back either.
        let rescan = Task { await model.scan() }
        rescan.cancel()
        await rescan.value
        #expect(model.phase == .ready)
        #expect(model.selectedBytes == 0)
    }

    @Test func whatWasSkippedStaysInTheReport() async throws {
        let home = try Home()
        let context = home.context()
        let model = DeveloperModel(context: context)
        await model.scan()
        // Worked on since the scan, so its folder is left alone.
        try home.file("git/old/package.json", bytes: 10)
        let summary = await model.cleanSelected(dryRun: false)
        #expect(summary.outcomes.contains { $0.skipped == "its project changed since the scan" })
        #expect(home.exists("git/old/node_modules/dep/index.js"))
        #expect(model.report?.row("packages.cargo") == nil)
        #expect(try row(model, "build.nodeModules").parts.count == 2)
        #expect(model.selectedBytes > 0)
    }

    @Test func aDryRunLeavesTheReportAlone() async throws {
        let home = try Home()
        let model = DeveloperModel(context: home.context())
        await model.scan()
        let selected = model.selectedBytes
        let summary = await model.cleanSelected(dryRun: true)
        #expect(summary.freedBytes == selected)
        #expect(model.selectedBytes == selected)
        #expect(!model.isOutdated)
    }

    @Test func whatTheUserTurnedOffStaysOffAfterARescan() async throws {
        let home = try Home()
        let model = DeveloperModel(context: home.context())
        await model.scan()
        model.toggle(try row(model, "packages.cargo"))
        #expect(model.checkState(of: try row(model, "packages.cargo")) == .off)
        await model.scan()
        #expect(model.checkState(of: try row(model, "packages.cargo")) == .off)
        #expect(model.checkState(of: try row(model, "packages.playwright")) == .on)
        // Ticked again, it is Sauber's to select again.
        model.toggle(try row(model, "packages.cargo"))
        await model.scan()
        #expect(model.checkState(of: try row(model, "packages.cargo")) == .on)

        // More than Sauber selects on its own is for once only: a rescan does not repeat it.
        let modules = try row(model, "build.nodeModules")
        #expect(model.checkState(of: modules) == .mixed)
        model.toggle(modules)
        #expect(model.checkState(of: modules) == .on)
        await model.scan()
        #expect(model.checkState(of: try row(model, "build.nodeModules")) == .mixed)
    }

    @Test func theWholeSectionStaysOffAfterARescan() async throws {
        let home = try Home()
        let model = DeveloperModel(context: home.context())
        await model.scan()
        model.setAllSelected(false)
        // Found for the first time by the rescan.
        try home.file(".npm/_cacache/content-v2/aa/one")
        await model.scan()
        #expect(model.report?.row("packages.npm") != nil)
        #expect(model.selectedBytes == 0)
        model.setAllSelected(true)
        #expect(model.selectedBytes == model.totals.safeBytes)
        await model.scan()
        #expect(model.selectedBytes == model.totals.safeBytes)
    }

    @Test func theScopeComesFromSettingsAtTheTimeOfTheScan() async throws {
        let home = try Home()
        let context = home.context()
        let model = DeveloperModel(context: context)
        #expect(model.scope == .staleOnly)
        context.settings.update { $0.developerScope = .everything }
        await model.scan()
        #expect(model.scope == .everything)
        #expect(model.checkState(of: try row(model, "build.nodeModules")) == .on)

        // Turned down to the stale part by hand: a rescan does not turn it up again.
        model.toggle(try row(model, "build.nodeModules"))
        model.toggle(try row(model, "build.nodeModules"))
        #expect(model.selection(of: try row(model, "build.nodeModules")) == .stale)
        await model.scan()
        #expect(model.selection(of: try row(model, "build.nodeModules")) == .stale)

        // A new scope starts afresh.
        model.toggle(try row(model, "packages.cargo"))
        context.settings.update { $0.developerScope = .staleOnly }
        model.applyScope(.staleOnly)
        #expect(model.report?.scope == .staleOnly)
        #expect(model.checkState(of: try row(model, "packages.cargo")) == .on)
        #expect(model.checkState(of: try row(model, "build.nodeModules")) == .mixed)
    }

    @Test func aCleanLeavesAloneWhatStaleOnlyLeavesAlone() async throws {
        let home = try Home()
        let context = home.context()
        context.settings.update { $0.developerScope = .everything }
        let model = DeveloperModel(context: context)
        await model.scan()
        model.toggle(try row(model, "packages.playwright"))
        // Changed in Settings; the Developer screen was not opened since.
        context.settings.update { $0.developerScope = .staleOnly }
        _ = await model.cleanSelected(dryRun: false)
        #expect(home.exists("git/active/node_modules/dep/index.js"))
        #expect(!home.exists("git/old/node_modules"))
        // What was turned off by hand is not turned on by it.
        #expect(home.exists("Library/Caches/ms-playwright/chromium-1260/program"))
    }

    @Test func everythingChosenLaterAddsNothingToAClean() async throws {
        let home = try Home()
        let context = home.context()
        let model = DeveloperModel(context: context)
        await model.scan()
        let shown = model.selectedBytes
        context.settings.update { $0.developerScope = .everything }
        let summary = await model.cleanSelected(dryRun: false)
        #expect(summary.freedBytes == shown)
        #expect(home.exists("git/active/node_modules/dep/index.js"))
    }

    @Test func theDemoKeepsItsFigures() async throws {
        let model = DeveloperModel(context: .demo(developer: true))
        await model.scan()
        #expect(ByteFormat.string(model.selectedBytes) == "164.7 GB")
        let containers = try #require(model.report?.group(.containers))
        #expect(model.figures(of: containers).selected == 7_000_000_000)
        #expect(model.figures(of: containers).total == 24_300_000_000)
        model.setAllSelected(false)
        #expect(model.selectedBytes == 0)
        model.loadDemo()
        #expect(ByteFormat.string(model.selectedBytes) == "164.7 GB")
    }
}
