import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

/// What the window shows while a clean runs, and its Stop button.
@MainActor @Suite struct CleanActivityTests {
    @Test func theCardHasWhatTheSectionReportsOnTopOfWhatCameBefore() {
        let progress = CleanProgress(done: 3, total: 12, title: "Git worktrees", freedBytes: 2_000, path: "~/git/tree")
        let activity = CleanActivity.of(.developer, progress, stopping: false, freedBefore: 500)
        #expect(activity.section == .developer && activity.title == "Git worktrees" && activity.path == "~/git/tree")
        #expect(activity.freedBytes == 2_500)
        #expect(activity.fraction == 0.25)
        // Before the first report there is nothing to divide by.
        #expect(CleanActivity.of(.systemJunk, nil, stopping: true, freedBefore: 0).fraction == 0)
    }

    @Test func nothingIsShownWhileNothingIsCleaned() {
        let app = AppModel(context: .demo())
        #expect(app.cleanActivity == nil && !app.showsCleanActivity)
        // Stop with nothing running changes nothing.
        app.stopCleaning()
        #expect(!app.developer.isStopping && !app.systemJunk.isStopping)
    }

    @Test func stopEndsADeveloperCleanAndTheScreenSaysSo() async throws {
        let h = try AppHome()
        defer { h.remove() }
        // go clears its own cache, and takes a moment over it.
        let cache = h.home.appendingPathComponent("Library/Caches/go-build").path
        let tools = try h.tool("go", "case \"$1\" in clean) sleep 0.5; rm -rf '\(cache)';; env) echo '\(cache)';; esac")
        let app = makeApp(h.context(tools: [tools]))
        app.startScan()
        _ = await becomes { app.phase == .results }
        #expect(app.developer.selectedBytes > 0)

        let run = Task { await app.developer.clean() }
        #expect(await becomes { app.developer.isCleaning })
        app.selection = .developer
        #expect(app.cleanActivity?.section == .developer && app.showsCleanActivity)
        app.selection = .largeFiles
        #expect(!app.showsCleanActivity, "only on the section that is cleaned, and on the Overview")
        app.selection = .overview
        #expect(app.showsCleanActivity)

        app.stopCleaning()
        #expect(app.developer.isStopping && app.cleanActivity?.isStopping == true)
        await run.value
        #expect(!app.developer.isCleaning && !app.developer.isStopping)
        #expect(app.developer.lastCleanWasStopped)
        #expect(app.cleanActivity == nil)
    }
}
