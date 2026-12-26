import AppKit
import Foundation
import SwiftUI
import Testing
@testable import SauberCore
@testable import SauberUI

/// The worktree rows as the Developer screen draws them, from a repository made with git.
@MainActor @Suite(.serialized) struct WorktreeRowsPicture {
    private static let git = URL(fileURLWithPath: "/usr/bin/git")

    private func git(_ folder: URL, _ arguments: String...) throws {
        let out = try ProcessRunner.runBlocking(
            Self.git, ["-C", folder.path, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"] + arguments,
            timeout: 60)
        #expect(out.ok, "git \(arguments.joined(separator: " ")): \(out.errorText)")
    }

    @Test func worktreesAreRowsOfTheirOwn() async throws {
        let home = try AppHome()
        defer { home.remove() }
        let tools = home.root.appendingPathComponent("tools")
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: tools.appendingPathComponent("git"), withDestinationURL: Self.git)
        let repo = try home.file("git/shop/README.md", bytes: 10).deletingLastPathComponent()
        try git(repo, "init", "-q", "-b", "main")
        try git(repo, "add", "-A")
        try git(repo, "commit", "-q", "-m", "first")
        for name in ["checkout-fix", "new-search", "try-cache"] {
            try git(repo, "worktree", "add", "-q", "-b", name, home.home.appendingPathComponent("git/shop-\(name)").path)
        }
        // One has a commit main lacks, one has a file in no commit, one is merged and old.
        try home.file("git/shop-new-search/search.txt", bytes: 2_000_000)
        try git(home.home.appendingPathComponent("git/shop-new-search"), "add", "-A")
        try git(home.home.appendingPathComponent("git/shop-new-search"), "commit", "-q", "-m", "search")
        try home.file("git/shop-try-cache/notes.txt", bytes: 3_000_000)
        // One was merged the way GitHub does it by default: all of its commits as one.
        let squashed = home.home.appendingPathComponent("git/shop-dark-mode")
        try git(repo, "worktree", "add", "-q", "-b", "dark-mode", squashed.path)
        for step in 1...2 {
            try home.file("git/shop-dark-mode/theme-\(step).txt", bytes: 1_000_000)
            try git(squashed, "add", "-A")
            try git(squashed, "commit", "-q", "-m", "theme \(step)")
        }
        try git(repo, "merge", "-q", "--squash", "dark-mode")
        try git(repo, "commit", "-q", "-m", "Dark mode (#12)")
        let old = Date().addingTimeInterval(-70 * 86_400)
        for name in ["shop-checkout-fix", "shop-dark-mode"] {
            for file in ["HEAD", "index", "logs/HEAD", "ORIG_HEAD"] {
                let path = repo.appendingPathComponent(".git/worktrees/\(name)/\(file)").path
                if FileManager.default.fileExists(atPath: path) { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: path) }
            }
        }

        let app = makeApp(home.context(tools: [tools]))
        app.settings.value.appearance = .dark
        await AppModel.look(app.developer)
        let rows = try #require(app.developer.report?.groups.first { $0.id == .worktrees }?.rows)
        #expect(rows.count == 4)
        #expect(rows.first { $0.title == "shop · dark-mode" }?.detail.hasPrefix("Merged into main by squash · nothing unsaved") == true)
        #expect(rows.first { $0.title == "shop · checkout-fix" }?.detail.hasPrefix("Merged into main · nothing unsaved") == true)
        #expect(rows.first { $0.title == "shop · try-cache" }?.blocked == "Unsaved work")
        let selection = try #require(app.developer.report?.defaultSelection())
        #expect(rows.filter { selection[$0.id] != .nothing }.map(\.title).sorted() == ["shop · checkout-fix", "shop · dark-mode"])

        app.selection = .developer
        let data = try Snapshot.png(of: AnyView(MainWindow().environment(app)), size: MainWindow.defaultSize, dark: true)
        if let folder = ProcessInfo.processInfo.environment["SAUBER_PICTURES"] {
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("worktrees.png"))
        }
    }
}
