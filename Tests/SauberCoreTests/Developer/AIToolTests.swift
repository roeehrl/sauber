import Foundation
import Testing
@testable import SauberCore

@Suite struct AIToolTests {
    /// A home folder with what a few coding agents leave in it.
    static func fixture() throws -> DeveloperFixture {
        let fx = try DeveloperFixture()
        // Caches and logs.
        try fx.file(".cache/codex-runtimes/codex-primary-runtime/bin/node", bytes: 60_000)
        try fx.file(".cache/opencode/bin/lsp", bytes: 20_000)
        try fx.file(".local/share/opencode/log/opencode.log", bytes: 20_000)
        try fx.file(".claude/debug/latest.txt", bytes: 20_000)
        // Settings, sign-ins and state: never part of any row.
        try fx.file(".claude/settings.json", text: "{}")
        try fx.file(".claude/history.jsonl", bytes: 4_000)
        try fx.file(".codex/auth.json", text: "{}")
        try fx.file(".codex/config.toml", text: "")
        try fx.file(".local/share/opencode/opencode.db", bytes: 20_000)
        try fx.file(".cache/huggingface/token", text: "hf_secret")
        try fx.file(".ollama/id_ed25519", text: "key")
        try fx.file(".gemini/antigravity/mcp_oauth_tokens.json", text: "{}")
        // Model downloads.
        try fx.file(".cache/huggingface/hub/models--org--name/blobs/abc", bytes: 90_000)
        try fx.file(".ollama/models/blobs/sha256-abc", bytes: 90_000)
        // Sessions.
        try fx.file(".claude/projects/-Users-you-git-app/session.jsonl", bytes: 30_000)
        try fx.file(".claude/file-history/abc/file@v1", bytes: 10_000)
        try fx.file(".codex/sessions/2026/12/rollout.jsonl", bytes: 30_000)
        try fx.file(".gemini/tmp/abc/chats/session.json", bytes: 30_000)
        return fx
    }

    private func allPaths(_ rows: [DeveloperRow]) -> [String] {
        rows.flatMap(\.parts).flatMap(\.paths).map(\.path)
    }

    @Test func threeRowsWithOnlyTheCachesSelected() async throws {
        let fx = try Self.fixture()
        let rows = await AIToolScanner(context: fx.context(), running: []).scan(progress: { _ in })
        #expect(rows.map(\.title) == ["Agent caches and logs", "Model downloads", "Session history"])

        let caches = rows[0], models = rows[1], sessions = rows[2]
        #expect(caches.defaultSelection(scope: .staleOnly) == .all)
        #expect(models.defaultSelection(scope: .everything) == DeveloperSelection.nothing)
        // Models somebody made or imported are in the same folders as the downloaded ones.
        #expect(models.holdsData)
        #expect(models.why.contains("made or imported"))
        #expect(models.whatHappens.contains("made or imported"))
        #expect(sessions.holdsData)
        #expect(sessions.defaultSelection(scope: .everything) == DeveloperSelection.nothing)

        #expect(models.detail == "~/.cache/huggingface ~/.ollama/models")
        #expect(sessions.detail == "~/.claude ~/.codex ~/.gemini")
        // Conversations are the user's own: they go to the Trash, never straight to nothing.
        #expect(sessions.parts.allSatisfy { $0.method == .trash })
        #expect(caches.parts.allSatisfy { $0.method == .deleteContents })
    }

    @Test func settingsSignInsAndStateAreInNoRow() async throws {
        let fx = try Self.fixture()
        let rows = await AIToolScanner(context: fx.context(), running: []).scan(progress: { _ in })
        let protected = [
            ".claude/settings.json", ".claude/history.jsonl", ".codex/auth.json", ".codex/config.toml",
            ".local/share/opencode/opencode.db", ".cache/huggingface/token", ".ollama/id_ed25519",
            ".gemini/antigravity/mcp_oauth_tokens.json",
        ].map { fx.url($0).path }
        for path in allPaths(rows) {
            for file in protected {
                #expect(file != path && !file.hasPrefix(path + "/"), "\(path) would take \(file) with it")
            }
        }
        // And no row takes a whole agent folder.
        let whole = [".claude", ".codex", ".gemini", ".ollama", ".cache", ".cache/huggingface", ".local/share"].map { fx.url($0).path }
        #expect(allPaths(rows).allSatisfy { !whole.contains($0) })
    }

    @Test func aCacheARunningAgentUsesIsLeftOut() async throws {
        let fx = try Self.fixture()
        func cachePaths(_ context: AppContext, running: [String]?) async -> [String] {
            let row = await AIToolScanner(context: context, running: running).cachesRow()
            return (row?.parts ?? []).flatMap(\.paths).map { context.env.display($0) }
        }
        let idle = await cachePaths(fx.context(), running: [])
        #expect(idle.contains("~/.cache/codex-runtimes"))

        let cli = await cachePaths(fx.context(), running: ["/opt/homebrew/bin/codex exec --json"])
        #expect(!cli.contains("~/.cache/codex-runtimes"))
        #expect(cli.contains("~/.claude/debug"))

        let app = await cachePaths(fx.context(running: ["com.openai.codex"]), running: [])
        #expect(!app.contains("~/.cache/codex-runtimes"))

        // Not knowing what runs is the same as it running.
        let unknown = await cachePaths(fx.context(), running: nil)
        #expect(!unknown.contains("~/.cache/codex-runtimes"))
        #expect(!unknown.contains("~/.cache/opencode"))
        #expect(unknown.contains("~/.claude/debug"))
    }

    @Test func aBrowserProfileInAnAgentsCacheKeepsTheFolder() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let earlier = await DeveloperScanner(context: context).scan()
        #expect(earlier.row("ai.caches")?.parts.contains { $0.id == "ai.caches:~/.cache/opencode" } == true)

        try fx.file(".cache/opencode/browser/Default/Login Data")
        let row = try #require(await AIToolScanner(context: context, running: []).cachesRow())
        #expect(!row.parts.contains { $0.id == "ai.caches:~/.cache/opencode" })

        // Signed in since the scan.
        let summary = await DeveloperCleaner(context: context).clean(earlier, selection: ["ai.caches": .all])
        #expect(summary.outcomes.filter { $0.skipped != nil }.map(\.id) == ["ai.caches:~/.cache/opencode"])
        #expect(fx.exists(".cache/opencode/browser/Default/Login Data"))
        #expect(!fx.exists(".claude/debug/latest.txt"))
    }

    @Test func oldVersionsGoButNotTheOneInUseOrTheNewest() async throws {
        let fx = try DeveloperFixture()
        let versions = ".local/share/claude/versions"
        for (i, v) in ["2.1.350", "2.1.352", "2.1.355", "2.1.357", "2.1.358"].enumerated() {
            try fx.file("\(versions)/\(v)", bytes: 30_000)
            try fx.age("\(versions)/\(v)", days: 50 - i * 10)
        }
        try fx.file("\(versions)/bundles/a", bytes: 30_000)
        try fx.folder(".local/bin")
        // The command points at an older version than the newest two.
        try FileManager.default.createSymbolicLink(
            at: fx.url(".local/bin/claude"), withDestinationURL: fx.url("\(versions)/2.1.352"))
        let folder = try #require(AIToolScanner.versionFolders.first { $0.title == "Claude Code" })

        let idle = AIToolScanner(context: fx.context(), running: []).oldVersions(folder).map(\.lastPathComponent).sorted()
        #expect(idle == ["2.1.350", "2.1.355"])

        // A session still running on an old version keeps it.
        let busy = AIToolScanner(context: fx.context(), running: [fx.url("\(versions)/2.1.350").path + " --resume"])
            .oldVersions(folder).map(\.lastPathComponent)
        #expect(busy == ["2.1.355"])

        #expect(AIToolScanner(context: fx.context(), running: nil).oldVersions(folder).isEmpty)

        let row = try #require(await AIToolScanner(context: fx.context(), running: []).cachesRow())
        let part = try #require(row.parts.first { $0.id == "ai.caches:~/.local/share/claude/versions" })
        #expect(part.method == .delete)
        #expect(part.paths.map(\.lastPathComponent).sorted() == ["2.1.350", "2.1.355"])
    }

    /// Newer Claude Code: an app per version in `bundles`, and a link beside it named after
    /// the version that leads to the program inside the app.
    @Test func oldAppVersionsGoTogetherWithTheirLinks() async throws {
        let fx = try DeveloperFixture()
        let versions = ".local/share/claude/versions"
        let names = ["2.1.352", "2.1.355", "2.1.357", "2.1.358"]
        for (i, v) in names.enumerated() {
            try fx.file("\(versions)/bundles/\(v)@abc.def/claude.app/Contents/MacOS/claude", bytes: 30_000)
            try fx.age("\(versions)/bundles/\(v)@abc.def", days: 50 - i * 10)
            try FileManager.default.createSymbolicLink(
                atPath: fx.url("\(versions)/\(v)").path,
                withDestinationPath: "bundles/\(v)@abc.def/claude.app/Contents/MacOS/claude")
        }
        try fx.folder(".local/bin")
        try FileManager.default.createSymbolicLink(
            at: fx.url(".local/bin/claude"), withDestinationURL: fx.url("\(versions)/2.1.358"))
        let folder = try #require(AIToolScanner.versionFolders.first { $0.title == "Claude Code" })

        let idle = AIToolScanner(context: fx.context(), running: []).oldVersions(folder).map(\.lastPathComponent).sorted()
        #expect(idle == ["2.1.352", "2.1.352@abc.def", "2.1.355", "2.1.355@abc.def"])

        // The path of the running program is the one inside the app.
        let program = fx.url("\(versions)/bundles/2.1.352@abc.def/claude.app/Contents/MacOS/claude").path
        let busy = AIToolScanner(context: fx.context(), running: ["claude --resume", program]).oldVersions(folder)
        #expect(busy.map(\.lastPathComponent).sorted() == ["2.1.355", "2.1.355@abc.def"])

        // The clean asks again what is running, and takes only the rest.
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let summary = await DeveloperCleaner(context: context, runningCommands: { [program] })
            .clean(report, selection: report.defaultSelection())
        #expect(summary.outcomes.flatMap(\.failures) == [])
        #expect(fx.children("\(versions)/bundles") == ["2.1.352@abc.def", "2.1.357@abc.def", "2.1.358@abc.def"])
        #expect(fx.children(versions) == ["2.1.352", "2.1.357", "2.1.358", "bundles"])
    }

    @Test func withoutTheCommandNoVersionIsOffered() throws {
        let fx = try DeveloperFixture()
        for v in ["1.0.0", "1.0.1", "1.0.2", "1.0.3"] {
            try fx.file(".local/share/claude/versions/\(v)", bytes: 30_000)
        }
        let folder = try #require(AIToolScanner.versionFolders.first { $0.title == "Claude Code" })
        #expect(AIToolScanner(context: fx.context(), running: []).oldVersions(folder).isEmpty)
    }

    @Test func excludedAgentFoldersAreLeftOut() async throws {
        let fx = try Self.fixture()
        let rows = await AIToolScanner(context: fx.context { $0.exclusions = ["~/.claude", "~/.cache/huggingface"] }, running: [])
            .scan(progress: { _ in })
        let shown = rows.flatMap(\.parts).flatMap(\.paths).map { fx.context().env.display($0) }
        #expect(!shown.contains { $0.hasPrefix("~/.claude") || $0.hasPrefix("~/.cache/huggingface") })
        #expect(shown.contains("~/.codex/sessions"))
        #expect(shown.contains("~/.ollama/models"))
    }
}
