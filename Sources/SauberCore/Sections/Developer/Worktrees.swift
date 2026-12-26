import Foundation

/// A git worktree: a second checkout of a repository in a folder of its own. Agents and
/// people make them for one branch and often leave them behind when the branch is merged.
struct Worktree: Sendable, Equatable {
    /// The repository it belongs to.
    var repository: URL
    var folder: URL
    /// The branch it has checked out, or nil when it is on no branch.
    var branch: String?
    /// The branch others are merged into ("origin/main"), if the repository shows one.
    var mainBranch: String?
    /// Everything in its branch is in the main branch already. Nil when that is not known.
    var isMerged: Bool?
    /// Commits that are not in the main branch.
    var commitsAhead: Int
    /// Changed and new files that are in no commit. Nil when git would not say.
    var unsavedFiles: Int?
    /// git keeps it from being removed (`git worktree lock`).
    var isLocked: Bool
    /// When something in it was last committed, checked out or staged.
    var lastUsed: Date?
}

/// Finds worktrees and asks git about each: its branch, whether that is merged, and whether
/// anything in it is unsaved. Reads only. git is told not to write even its usual notes
/// (`--no-optional-locks`) and to start no file watcher.
struct WorktreeScanner: Sendable {
    let context: AppContext
    /// The command lines of running programs, or nil when they cannot be listed.
    let running: [String]?

    static let rowPrefix = "worktree:"
    /// How deep below a searched folder a repository is looked for.
    static let depth = 6

    init(context: AppContext, running: [String]? = []) {
        self.context = context
        self.running = running
    }

    func scan(progress: @escaping @Sendable (String) -> Void) async -> DeveloperGroup {
        let env = context.env
        // Without git there is nobody to ask, and nothing here is guessed.
        guard let git = env.tool("git") else { return DeveloperGroup(id: .worktrees, rows: []) }
        let settings = context.settings.value
        let exclusions = settings.exclusions.map { env.expand($0) }
        let roots = BuildFolderScanner(context: context, running: running).roots()
        let repositories = Self.repositories(in: roots, home: env.home, exclusions: exclusions)

        var found: [Worktree] = []
        for repository in repositories {
            if Task.isCancelled { break }
            progress(env.display(repository))
            found += await Self.worktrees(of: repository, git: git)
        }
        let safety = PathSafety(env: env)
        found = found.filter { tree in
            DeveloperPaths.isInside(tree.folder, env.home) && safety.isSafe(tree.folder, method: .delete)
                && !exclusions.contains { SettingsPaths.covers($0, tree.folder) }
        }
        let sizes = await FSScan.measure(all: found.map(\.folder))
        let cutoff = env.now().addingTimeInterval(-Double(settings.staleBuildFolderDays) * 86_400)
        // A program that runs from a worktree is using it, whatever the dates say. So is
        // every worktree while the running programs are not known.
        let inUse = running.map { CommandText($0 + RunningCommands.backgroundJobs(env)) }

        let rows = zip(found, sizes).map { tree, size -> DeveloperRow in
            let busy = inUse.map { $0.names(tree.folder) } ?? true
            let old = tree.lastUsed.map { $0 < cutoff } ?? false
            let clean = tree.unsavedFiles == 0
            // What Sauber selects by itself: merged, nothing unsaved, left alone for a while.
            let stale = tree.isMerged == true && clean && old && !busy && !tree.isLocked
            let blocked: String? = if tree.unsavedFiles == nil {
                "git could not read it"
            } else if !clean {
                "Unsaved work"
            } else if tree.isLocked {
                "Locked in git"
            } else if busy {
                "In use"
            } else {
                nil
            }
            let part = DeveloperPart(
                id: Self.rowPrefix + tree.folder.path, title: "Worktree \(env.display(tree.folder))", paths: [tree.folder],
                method: .command(tool: "git", arguments: ["-C", tree.repository.path, "worktree", "remove", tree.folder.path]),
                bytes: size.bytes, items: max(size.files, 1), stale: stale, modified: tree.lastUsed)
            return DeveloperRow(
                id: Self.rowPrefix + tree.folder.path,
                title: "\(tree.repository.lastPathComponent) · \(tree.branch ?? "no branch")",
                detail: Self.detail(tree, now: env.now()), evidence: env.display(tree.folder), layout: .twoLine, parts: [part],
                blocked: blocked, why: Self.why(tree, days: settings.staleBuildFolderDays),
                whatHappens: "Sauber runs git worktree remove. The folder goes, and with it files git ignores there, such as .env. "
                    + "The branch and its commits stay in the repository. git refuses if something in it changed since this scan.")
        }
        return DeveloperGroup(id: .worktrees, rows: rows.sorted { ($0.totalBytes, $1.id) > ($1.totalBytes, $0.id) })
    }

    // MARK: - Words

    /// "Merged into main · nothing unsaved · used 3 months ago"
    static func detail(_ tree: Worktree, now: Date) -> String {
        let main = tree.mainBranch.map { $0.hasPrefix("origin/") ? String($0.dropFirst(7)) : $0 }
        let merged: String = switch tree.isMerged {
        case true?: "merged into \(main ?? "the main branch")"
        case false?: "\(ByteFormat.count(tree.commitsAhead)) \(tree.commitsAhead == 1 ? "commit" : "commits") not in \(main ?? "the main branch")"
        case nil: "not known whether merged"
        }
        let unsaved: String = switch tree.unsavedFiles {
        case 0?: "nothing unsaved"
        case let n?: "\(ByteFormat.count(n)) unsaved \(n == 1 ? "file" : "files")"
        case nil: "unsaved work not known"
        }
        let used = tree.lastUsed.map { "used \(MaintenanceText.ago($0, now: now))" } ?? "last use not known"
        // What keeps it from being removed comes first, where a narrow row still shows it.
        let parts = tree.unsavedFiles == 0 ? [merged, unsaved, used] : [unsaved, merged, used]
        let line = parts.joined(separator: " · ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    static func why(_ tree: Worktree, days: Int) -> String {
        if tree.unsavedFiles != 0 {
            return "It has changes that are in no commit. Removing it would lose them, so Sauber leaves it alone. Commit or discard them first."
        }
        if tree.isMerged == true {
            return "Everything in its branch is in the main branch already and nothing in it is unsaved. "
                + "Sauber selects it once it has not been used for \(days) days."
        }
        return "Nothing in it is unsaved, and its commits stay in the repository when the folder goes. "
            + "The branch is not merged, so Sauber does not select it for you."
    }

    // MARK: - Finding

    /// The repositories below `roots` that have worktrees. A repository is not searched
    /// further: its worktrees are on its own list, wherever their folders are.
    static func repositories(in roots: [URL], home: URL, exclusions: [URL]) -> [URL] {
        var found: [URL] = []
        var seen = Set<String>()
        var queue = roots.map { ($0.standardizedFileURL, 0) }
        while let (folder, level) = queue.popLast() {
            guard seen.insert(folder.path).inserted, !exclusions.contains(where: { SettingsPaths.covers($0, folder) }) else { continue }
            let git = folder.appendingPathComponent(".git")
            if FSScan.exists(git) {
                // A folder for each worktree it has, in ".git/worktrees". A ".git" that is a
                // file is a worktree or a submodule itself.
                if FSScan.isFolder(git), !FSScan.children(git.appendingPathComponent("worktrees")).isEmpty { found.append(folder) }
                continue
            }
            guard level < depth else { continue }
            let isHome = folder.path == home.standardizedFileURL.path
            for child in FSScan.children(folder) where FSScan.isFolder(child) {
                let name = child.lastPathComponent
                if name.hasPrefix(".") || BuildFolderFinder.skippedNames.contains(name) { continue }
                if isHome, BuildFolderFinder.homeSkips.contains(name) { continue }
                if BuildFolderFinder.bundleExtensions.contains(child.pathExtension.lowercased()) { continue }
                queue.append((child, level + 1))
            }
        }
        return found.sorted { $0.path < $1.path }
    }

    private static func ask(_ git: URL, in folder: URL, _ arguments: [String]) async -> ProcessOutput? {
        try? await ProcessRunner.run(
            git, ["-C", folder.path, "--no-optional-locks", "-c", "core.fsmonitor=false"] + arguments, timeout: 30)
    }

    /// The worktrees of one repository other than its own folder, with what git says of each.
    static func worktrees(of repository: URL, git: URL) async -> [Worktree] {
        guard let list = await ask(git, in: repository, ["worktree", "list", "--porcelain"]), list.ok else { return [] }
        let main = await mainBranch(of: repository, git: git)
        var trees: [Worktree] = []
        // The first on the list is the repository's own folder.
        for entry in parse(list.text).dropFirst() where !entry.isPrunable && FSScan.isFolder(entry.folder) {
            if Task.isCancelled { break }
            var tree = Worktree(
                repository: repository, folder: entry.folder, branch: entry.branch, mainBranch: main, isMerged: nil,
                commitsAhead: 0, unsavedFiles: nil, isLocked: entry.isLocked, lastUsed: lastUsed(entry.folder))
            if let status = await ask(git, in: entry.folder, ["status", "--porcelain"]), status.ok {
                tree.unsavedFiles = status.text.split(whereSeparator: \.isNewline).count
            }
            if let main {
                if let inside = await ask(git, in: entry.folder, ["merge-base", "--is-ancestor", "HEAD", main]), inside.status <= 1 {
                    tree.isMerged = inside.status == 0
                }
                // Merged by rebasing or cherry-picking: other commits with the same changes.
                if tree.isMerged == false, let left = await ask(git, in: entry.folder, ["cherry", main, "HEAD"]), left.ok {
                    tree.commitsAhead = left.text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("+") }.count
                    tree.isMerged = tree.commitsAhead == 0
                }
            }
            trees.append(tree)
        }
        return trees
    }

    struct Entry: Equatable {
        var folder: URL
        var branch: String?
        var isLocked = false
        var isPrunable = false
    }

    /// Reads `git worktree list --porcelain`: blocks of lines, one block per worktree.
    static func parse(_ text: String) -> [Entry] {
        var entries: [Entry] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 1)
            let value = parts.count > 1 ? String(parts[1]) : ""
            switch parts.first {
            case "worktree": entries.append(Entry(folder: URL(fileURLWithPath: value).standardizedFileURL))
            case "branch": entries[safe: entries.count - 1]?.branch = value.hasPrefix("refs/heads/") ? String(value.dropFirst(11)) : value
            case "locked": entries[safe: entries.count - 1]?.isLocked = true
            case "prunable": entries[safe: entries.count - 1]?.isPrunable = true
            default: break
            }
        }
        return entries
    }

    /// The branch work is merged into: what the remote calls its default, or the first of
    /// the usual names that exists.
    static func mainBranch(of repository: URL, git: URL) async -> String? {
        if let head = await ask(git, in: repository, ["symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD"]), head.ok {
            let name = head.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        for name in ["origin/main", "origin/master", "main", "master"] {
            if let there = await ask(git, in: repository, ["rev-parse", "-q", "--verify", name + "^{commit}"]), there.ok { return name }
        }
        return nil
    }

    /// When git last wrote something for this worktree: a commit, a checkout, a staged file.
    static func lastUsed(_ folder: URL) -> Date? {
        guard let pointer = try? String(contentsOf: folder.appendingPathComponent(".git"), encoding: .utf8),
              pointer.hasPrefix("gitdir:")
        else { return nil }
        let admin = URL(fileURLWithPath: pointer.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: folder)
        let dates = ["HEAD", "index", "logs/HEAD", "ORIG_HEAD"].compactMap { name in
            (try? FileManager.default.attributesOfItem(atPath: admin.appendingPathComponent(name).path))?[.modificationDate] as? Date
        }
        return dates.max()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        get { indices.contains(index) ? self[index] : nil }
        set {
            if let newValue, indices.contains(index) { self[index] = newValue }
        }
    }
}
