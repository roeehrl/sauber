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
        #expect(tool == "git" && arguments.count == 7 && arguments[4...5] == ["worktree", "remove"])
        #expect(arguments[0...1] == ["-c", "status.showUntrackedFiles=all"])
        #expect(arguments[3].hasSuffix("/git/app") && arguments[6].hasSuffix("/git/merged"))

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

    @Test func aMergedWorktreeIsSelectedAfterADayNotAMonth() async throws {
        let repo = try Repo()
        for name in ["yesterday", "today"] {
            let tree = try repo.worktree(name)
            try Data("two\n".utf8).write(to: tree.appendingPathComponent("\(name).txt"))
            try repo.commit(name, in: tree)
            try repo.git("merge", "-q", name)
        }
        try repo.age("yesterday", days: 2)
        let rows = await repo.scan()
        let old = try row(rows, "yesterday")
        #expect(old.defaultSelection(scope: .staleOnly) != .nothing && old.blocked == nil, "everything in it is in main")
        #expect(old.why.contains("left alone for a day"))
        let new = try row(rows, "today")
        #expect(new.defaultSelection(scope: .staleOnly) == .nothing && new.blocked == nil, "it was used within the day")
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
        let shown = ["-c", "status.showUntrackedFiles=all"]
        #expect(CleanEngine.isAllowedGit(shown + ["-C", "/Users/you/git/app", "worktree", "remove", folder.path], paths: [folder]))
        #expect(CleanEngine.isAllowedGit(WorktreeScanner.removal(of: folder, in: URL(fileURLWithPath: "/Users/you/git/app")), paths: [folder]))
        for bad in [
            ["-C", "/Users/you/git/app", "worktree", "remove", folder.path],
            shown + ["-C", "/Users/you/git/app", "worktree", "remove", "--force"],
            shown + ["-C", "/Users/you/git/app", "worktree", "remove", "/Users/you/git/other"],
            ["-c", "status.showUntrackedFiles=no", "-C", "/Users/you/git/app", "worktree", "remove", folder.path],
            ["-c", "core.hooksPath=/tmp/x", "-C", "/Users/you/git/app", "worktree", "remove", folder.path],
            shown + ["-C", "/Users/you/git/app", "clean", "-fdx", folder.path],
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

    // MARK: - Merged without its commits

    /// A branch with two commits, squashed into main as one, GitHub's way.
    private func squashed(_ repo: Repo, _ name: String) throws -> URL {
        let tree = try repo.worktree(name)
        try Data("one\n".utf8).write(to: tree.appendingPathComponent("\(name).txt"))
        try repo.commit("a start", in: tree)
        try Data("one\ntwo\n".utf8).write(to: tree.appendingPathComponent("\(name).txt"))
        try repo.commit("more", in: tree)
        try repo.git("merge", "-q", "--squash", name)
        try repo.git("commit", "-q", "-m", "\(name) (#1)")
        return tree
    }

    @Test func mergedBySquashCountsAsMerged() async throws {
        let repo = try Repo()
        _ = try squashed(repo, "squashed")
        // Main moves on afterwards, in another file and in the same one.
        try repo.fx.file("git/app/other.txt", text: "y\n")
        try repo.commit("meanwhile")
        try repo.age("squashed", days: 90)
        let objects = try repo.git("count-objects", "-v")

        let found = try row(await repo.scan(), "squashed")
        #expect(found.detail.hasPrefix("Merged into main by squash · nothing unsaved"), "\(found.detail)")
        #expect(found.defaultSelection(scope: .staleOnly) != .nothing && found.blocked == nil)
        #expect(found.why.contains("merged by squash"))
        #expect(try repo.git("count-objects", "-v") == objects, "the checks write nothing into the repository")
    }

    @Test func aSquashThatMainTookBackIsNotSelected() async throws {
        let repo = try Repo()
        _ = try squashed(repo, "undone")
        try repo.git("revert", "--no-edit", "HEAD")
        try repo.age("undone", days: 90)
        let found = try row(await repo.scan(), "undone")
        #expect(found.detail.hasPrefix("Merged by squash, changed in main since"), "\(found.detail)")
        #expect(found.defaultSelection(scope: .staleOnly) == .nothing && found.blocked == nil)
    }

    @Test func aBranchThatWentOnAfterItsSquashIsNotMerged() async throws {
        let repo = try Repo()
        let tree = try squashed(repo, "wenton")
        try Data("three\n".utf8).write(to: tree.appendingPathComponent("later.txt"))
        try repo.commit("after the merge", in: tree)
        try repo.age("wenton", days: 90)
        let found = try row(await repo.scan(), "wenton")
        #expect(found.detail.contains("not in main"), "\(found.detail)")
        #expect(found.defaultSelection(scope: .staleOnly) == .nothing)
    }

    @Test func mainHavingEverythingCountsAsMerged() async throws {
        let repo = try Repo()
        let tree = try repo.worktree("same")
        try Data("a\nb\n".utf8).write(to: tree.appendingPathComponent("same.txt"))
        try repo.commit("one way", in: tree)
        try Data("more\n".utf8).write(to: tree.appendingPathComponent("second.txt"))
        try repo.commit("and more", in: tree)
        // Main gets the same files in commits of its own, with something else in between.
        try repo.fx.file("git/app/same.txt", text: "a\nb\n")
        try repo.fx.file("git/app/unrelated.txt", text: "z\n")
        try repo.commit("another way")
        try repo.fx.file("git/app/second.txt", text: "more\n")
        try repo.commit("the rest")
        let found = try row(await repo.scan(), "same")
        #expect(found.detail.hasPrefix("Main already has everything in it"), "\(found.detail)")
    }

    @Test func commitsThatAddUpToNothingCountAsMerged() async throws {
        let repo = try Repo()
        let tree = try repo.worktree("nothing")
        try Data("x\n".utf8).write(to: tree.appendingPathComponent("try.txt"))
        try repo.commit("a try", in: tree)
        try repo.git(in: tree, "revert", "--no-edit", "HEAD")
        try repo.fx.file("git/app/other.txt", text: "y\n")
        try repo.commit("meanwhile")
        let found = try row(await repo.scan(), "nothing")
        #expect(found.detail.hasPrefix("No changes of its own"), "\(found.detail)")
    }

    // MARK: - What must keep a worktree

    @Test func filesGitWasToldToHideStillCountAsUnsaved() async throws {
        let repo = try Repo()
        let tree = try repo.worktree("hidden")
        try repo.git("config", "status.showUntrackedFiles", "no")
        try Data("x\n".utf8).write(to: tree.appendingPathComponent("notes.txt"))
        try repo.age("hidden", days: 90)
        let rows = await repo.scan()
        let found = try row(rows, "hidden")
        #expect(found.blocked == "Unsaved work" && found.detail.hasPrefix("1 unsaved file"), "\(found.detail)")

        // And if it is asked for anyway, git refuses.
        let cleaner = DeveloperCleaner(context: repo.fx.context(), runningCommands: { [] })
        let report = DeveloperReport(
            groups: [DeveloperGroup(id: .worktrees, rows: rows)], scope: .staleOnly, staleBuildFolderDays: 30,
            staleSimulatorDays: 60, notes: [])
        var forced = found
        forced.blocked = nil
        let forcedReport = DeveloperReport(
            groups: [DeveloperGroup(id: .worktrees, rows: [forced])], scope: report.scope, staleBuildFolderDays: 30,
            staleSimulatorDays: 60, notes: [])
        _ = await cleaner.clean(forcedReport, selection: [forced.id: .all])
        #expect(FSScan.exists(tree.appendingPathComponent("notes.txt")))
    }

    @Test func ignoredFilesAreCountedAndDoNotBlock() async throws {
        let repo = try Repo()
        try repo.fx.file("git/app/.gitignore", text: ".env\n")
        try repo.commit("ignore")
        let tree = try repo.worktree("env")
        try Data("KEY=1\n".utf8).write(to: tree.appendingPathComponent(".env"))
        let found = try row(await repo.scan(), "env")
        #expect(found.blocked == nil && found.detail.contains("nothing unsaved"))
        #expect(found.whatHappens.contains("1 file or folder git ignores there"), "\(found.whatHappens)")
    }

    @Test func aCommitOnNoBranchKeepsTheWorktree() async throws {
        let repo = try Repo()
        let loose = repo.fx.url("git/loose")
        try repo.git("worktree", "add", "-q", "--detach", loose.path)
        try Data("x\n".utf8).write(to: loose.appendingPathComponent("only-here.txt"))
        try repo.commit("on no branch", in: loose)
        // On no branch as well, but its commit is main's.
        let held = repo.fx.url("git/held")
        try repo.git("worktree", "add", "-q", "--detach", held.path)
        for name in ["loose", "held"] { try repo.age(name, days: 90) }

        let rows = await repo.scan()
        let a = try row(rows, "loose")
        #expect(a.blocked == "Commits on no branch" && a.title == "app · no branch", "\(a.detail)")
        #expect(a.nextSelection(after: .nothing) == .nothing)
        let b = try row(rows, "held")
        #expect(b.blocked == nil && b.defaultSelection(scope: .staleOnly) != .nothing)
        #expect(b.whatHappens.contains("It is on no branch"))
    }

    @Test func aBisectOrRebaseLeftHalfWayKeepsTheWorktree() async throws {
        let repo = try Repo()
        try repo.fx.file("git/app/two.txt", text: "2\n")
        try repo.commit("second")
        try repo.fx.file("git/app/three.txt", text: "3\n")
        try repo.commit("third")
        let tree = try repo.worktree("search")
        try repo.git(in: tree, "bisect", "start", "HEAD", "HEAD~2")
        try repo.age("search", days: 90)

        let rows = await repo.scan()
        let found = try row(rows, "search")
        #expect(found.blocked == "A bisect in progress", "\(found.detail)")
        #expect(found.defaultSelection(scope: .staleOnly) == .nothing)
        #expect(found.why.contains("never finished"))

        // The cleaner looks again: git itself would remove it without a word.
        var forced = found
        forced.blocked = nil
        let report = DeveloperReport(
            groups: [DeveloperGroup(id: .worktrees, rows: [forced])], scope: .staleOnly, staleBuildFolderDays: 30,
            staleSimulatorDays: 60, notes: [])
        let summary = await DeveloperCleaner(context: repo.fx.context(), runningCommands: { [] }).clean(report, selection: [forced.id: .all])
        #expect(FSScan.exists(tree))
        #expect(summary.outcomes.first?.skipped == "a bisect is in progress in it")
    }

    @Test func aDeletedRemoteBranchIsAHintAndNothingMore() {
        var tree = Worktree(
            repository: URL(fileURLWithPath: "/Users/you/git/app"), folder: URL(fileURLWithPath: "/Users/you/git/tree"), branch: "idea",
            mainBranch: "origin/main", isMerged: false, commitsAhead: 2, unsavedFiles: 0, isLocked: false, lastUsed: nil)
        tree.upstreamGone = true
        #expect(WorktreeScanner.detail(tree, now: Date()).hasPrefix("2 commits not in main, remote branch deleted"))
        #expect(WorktreeScanner.why(tree).contains("git cannot tell which"))
    }
}
