import Foundation
import Testing
@testable import SauberCore

/// Worktrees of a repository made with the real git, in a stand-in home folder.
@Suite(.serialized) struct WorktreeTests {
    private static let git = URL(fileURLWithPath: "/usr/bin/git")

    private final class Repo {
        let fx: DeveloperFixture
        let folder: URL

        init() throws {
            fx = try DeveloperFixture()
            // The real git, found where the stand-in Mac keeps its tools.
            try FileManager.default.createSymbolicLink(at: fx.tools.appendingPathComponent("git"), withDestinationURL: WorktreeTests.git)
            folder = try fx.folder("git/app")
            try git("init", "-q", "-b", "main")
            try fx.file("git/app/README.md", text: "one\n")
            try commit("first")
        }

        @discardableResult
        func git(in where: URL? = nil, _ arguments: String...) throws -> String {
            let out = try ProcessRunner.runBlocking(
                WorktreeTests.git,
                ["-C", (`where` ?? folder).path, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"] + arguments,
                timeout: 60)
            guard out.ok else { throw AgentLinkError("git \(arguments.joined(separator: " ")): \(out.errorText)") }
            return out.text
        }

        func commit(_ message: String, in where: URL? = nil) throws {
            try git(in: `where`, "add", "-A")
            try git(in: `where`, "commit", "-q", "-m", message)
        }

        /// A worktree beside the repository, on a new branch.
        func worktree(_ name: String) throws -> URL {
            let url = fx.url("git/\(name)")
            try git("worktree", "add", "-q", "-b", name, url.path)
            return url
        }

        /// Makes git's notes for a worktree look `days` old.
        func age(_ name: String, days: Int) throws {
            let admin = folder.appendingPathComponent(".git/worktrees/\(name)")
            let date = Date().addingTimeInterval(-Double(days) * 86_400)
            for file in ["HEAD", "index", "logs/HEAD", "ORIG_HEAD"] where FSScan.exists(admin.appendingPathComponent(file)) {
                try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: admin.appendingPathComponent(file).path)
            }
        }

        func scan(running: [String]? = []) async -> [DeveloperRow] {
            await WorktreeScanner(context: fx.context(), running: running).scan { _ in }.rows
        }
    }

    private func row(_ rows: [DeveloperRow], _ name: String) throws -> DeveloperRow {
        try #require(rows.first { $0.id.hasSuffix("/git/\(name)") })
    }

    @Test func aMergedWorktreeNobodyUsesIsSelectedAndTheOthersAreNot() async throws {
        let repo = try Repo()
        // Merged: its commit is in main.
        let merged = try repo.worktree("merged")
        try Data("two\n".utf8).write(to: merged.appendingPathComponent("more.txt"))
        try repo.commit("more", in: merged)
        try repo.git("merge", "-q", "merged")
        // Not merged: a commit main does not have.
        let open = try repo.worktree("open")
        try Data("x\n".utf8).write(to: open.appendingPathComponent("idea.txt"))
        try repo.commit("an idea", in: open)
        // Unsaved: a file in no commit.
        let dirty = try repo.worktree("dirty")
        try Data("x\n".utf8).write(to: dirty.appendingPathComponent("draft.txt"))
        // Merged, but used today.
        _ = try repo.worktree("fresh")
        for name in ["merged", "open", "dirty"] { try repo.age(name, days: 90) }

        let rows = await repo.scan()
        #expect(rows.count == 4)
        let scope = SauberSettings.DeveloperScope.staleOnly

        let a = try row(rows, "merged")
        #expect(a.title == "app · merged")
        #expect(a.detail.hasPrefix("Merged into main · nothing unsaved · used "))
        #expect(a.defaultSelection(scope: scope) != .nothing && a.blocked == nil, "\(a.parts[0].stale) \(String(describing: a.parts[0].modified))")
        guard case .command(let tool, let arguments) = a.parts[0].method else { Issue.record("not a command"); return }
        #expect(tool == "git" && arguments.count == 5 && arguments[2...3] == ["worktree", "remove"])
        #expect(arguments[1].hasSuffix("/git/app") && arguments[4].hasSuffix("/git/merged"))

        let b = try row(rows, "open")
        #expect(b.detail.hasPrefix("1 commit not in main · nothing unsaved"))
        #expect(b.defaultSelection(scope: scope) == .nothing && b.blocked == nil, "its commits stay, but it is not chosen for you")
        #expect(b.defaultSelection(scope: .everything) == .nothing)

        let c = try row(rows, "dirty")
        #expect(c.detail.hasPrefix("1 unsaved file · merged into main"))
        #expect(c.blocked == "Unsaved work")
        #expect(c.nextSelection(after: .nothing) == .nothing, "it cannot be ticked at all")

        let d = try row(rows, "fresh")
        #expect(d.detail.hasPrefix("Merged into main"))
        #expect(d.defaultSelection(scope: scope) == .nothing, "an agent may have just made it")
    }

    @Test func aWorktreeAProgramRunsInIsLeftAlone() async throws {
        let repo = try Repo()
        let tree = try repo.worktree("busy")
        try repo.age("busy", days: 90)
        #expect(try row(await repo.scan(running: ["node \(tree.path)/server.js"]), "busy").blocked == "In use")
        #expect(try row(await repo.scan(running: nil), "busy").blocked == "In use", "not knowing counts as in use")
        #expect(try row(await repo.scan(), "busy").blocked == nil)
    }

    @Test func mergedByRebaseCountsAsMerged() async throws {
        let repo = try Repo()
        let tree = try repo.worktree("rebased")
        try Data("x\n".utf8).write(to: tree.appendingPathComponent("change.txt"))
        try repo.commit("a change", in: tree)
        // Main moves on, then takes the same change as a commit of its own.
        try repo.fx.file("git/app/other.txt", text: "y\n")
        try repo.commit("meanwhile")
        try repo.git("cherry-pick", "rebased")
        let found = try row(await repo.scan(), "rebased")
        #expect(found.detail.hasPrefix("Merged into main"))
    }

    @Test func removingGoesThroughGitAndKeepsTheBranch() async throws {
        let repo = try Repo()
        let merged = try repo.worktree("merged")
        let dirty = try repo.worktree("dirty")
        for name in ["merged", "dirty"] { try repo.age(name, days: 90) }
        let rows = await repo.scan()
        // Something changes after the scan: git itself refuses then.
        try Data("x\n".utf8).write(to: dirty.appendingPathComponent("late.txt"))

        let context = repo.fx.context()
        let cleaner = DeveloperCleaner(context: context, runningCommands: { [] })
        let report = DeveloperReport(
            groups: [DeveloperGroup(id: .worktrees, rows: rows)], scope: .staleOnly, staleBuildFolderDays: 30,
            staleSimulatorDays: 60, notes: [])
        let summary = await cleaner.clean(report, selection: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, DeveloperSelection.all) }))
        let gone = !FSScan.exists(merged)
        #expect(gone, "\(summary.outcomes.map { "\($0.title): \($0.skipped ?? "") \($0.failures)" })")
        #expect(FSScan.exists(dirty.appendingPathComponent("late.txt")), "\(summary.outcomes.map { $0.failures })")
        #expect(try repo.git("branch", "--list", "merged").contains("merged"), "the branch stays")
        #expect(try !repo.git("worktree", "list").contains("/git/merged "))
        #expect(summary.outcomes.contains { !$0.failures.isEmpty })
    }

    @Test func gitIsGivenOneCommandAndNoOther() {
        let folder = URL(fileURLWithPath: "/Users/you/git/tree")
        #expect(CleanEngine.isAllowedGit(["-C", "/Users/you/git/app", "worktree", "remove", folder.path], paths: [folder]))
        for bad in [
            ["-C", "/Users/you/git/app", "worktree", "remove", "--force"],
            ["-C", "/Users/you/git/app", "worktree", "remove", "/Users/you/git/other"],
            ["-C", "/Users/you/git/app", "worktree", "remove", "--force", folder.path],
            ["-C", "/Users/you/git/app", "clean", "-fdx", folder.path],
            ["-C", "/Users/you/git/app", "branch", "-D", folder.path],
            ["worktree", "remove", folder.path],
        ] {
            #expect(!CleanEngine.isAllowedGit(bad, paths: [folder]), "\(bad)")
        }
    }

    @Test func aRepositoryWithoutWorktreesAndAMacWithoutGitGiveNothing() async throws {
        let repo = try Repo()
        #expect(await repo.scan().isEmpty)
        _ = try repo.worktree("one")
        try FileManager.default.removeItem(at: repo.fx.tools.appendingPathComponent("git"))
        #expect(await repo.scan().isEmpty)
    }

    @Test func readsGitsList() {
        let entries = WorktreeScanner.parse("""
            worktree /Users/you/git/app
            HEAD 1111111111111111111111111111111111111111
            branch refs/heads/main

            worktree /Users/you/git/app two
            HEAD 2222222222222222222222222222222222222222
            detached
            locked by hand

            worktree /Users/you/git/gone
            HEAD 3333333333333333333333333333333333333333
            branch refs/heads/feature/x
            prunable gitdir file points to non-existent location
            """)
        #expect(entries.map(\.folder.path) == ["/Users/you/git/app", "/Users/you/git/app two", "/Users/you/git/gone"])
        #expect(entries.map(\.branch) == ["main", nil, "feature/x"])
        #expect(entries.map(\.isLocked) == [false, true, false])
        #expect(entries.map(\.isPrunable) == [false, false, true])
    }
}
