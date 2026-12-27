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
    /// How its branch got into the main branch, when it did.
    var landed: Landed? = nil
    /// What git is in the middle of there ("A rebase"), if anything.
    var operation: String? = nil
    /// It is on no branch and its commit is on none either: removing it would orphan the commit.
    var looseCommits = false
    /// Files and folders git ignores there, such as .env. They go with the folder.
    var ignoredFiles = 0
    /// The branch followed one on the remote that is no longer there.
    var upstreamGone = false

    /// How a branch's work came to be in the main branch.
    enum Landed: Sendable, Equatable {
        /// Its commits are in the main branch.
        case merged
        /// The main branch has commits of its own with the same changes.
        case rebased
        /// It changes nothing: its commits add up to no difference.
        case noChanges
        /// The main branch has one commit with all of its changes.
        case squashed
        /// Merging it into the main branch would change nothing there.
        case contained
        /// It was merged as one commit, and the main branch has since taken that back or changed it.
        case undone
    }
}

/// Finds worktrees and asks git about each: its branch, whether that is merged, and whether
/// anything in it is unsaved. Reads only. git is told not to write even its usual notes
/// (`--no-optional-locks`) and to start no file watcher.
struct WorktreeScanner: Sendable {
    let context: AppContext
    /// The command lines of running programs, or nil when they cannot be listed.
    let running: [String]?

    static let rowPrefix = "worktree:"
    /// How long a merged worktree is left alone before Sauber selects it.
    static let restHours = 24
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
        // A merged worktree holds nothing the main branch lacks, so it need not wait as long
        // as a build folder does. One day keeps a worktree that was only just made, and whose
        // branch still equals the main branch, from looking finished.
        let cutoff = env.now().addingTimeInterval(-Double(Self.restHours) * 3600)
        // A program that runs from a worktree is using it, whatever the dates say. So is
        // every worktree while the running programs are not known.
        let inUse = running.map { CommandText($0 + RunningCommands.backgroundJobs(env)) }

        let rows = zip(found, sizes).map { tree, size -> DeveloperRow in
            let busy = inUse.map { $0.names(tree.folder) } ?? true
            let old = tree.lastUsed.map { $0 < cutoff } ?? false
            let clean = tree.unsavedFiles == 0
            // What Sauber selects by itself: merged, nothing unsaved, left alone for a day.
            let stale = tree.isMerged == true && clean && old && !busy && !tree.isLocked && tree.operation == nil && !tree.looseCommits
            let blocked: String? = if tree.unsavedFiles == nil {
                L("git could not read it")
            } else if !clean {
                L("Unsaved work")
            } else if let operation = tree.operation {
                L("\(operation) in progress")
            } else if tree.looseCommits {
                L("Commits on no branch")
            } else if tree.isLocked {
                L("Locked in git")
            } else if busy {
                L("In use")
            } else {
                nil
            }
            let part = DeveloperPart(
                id: Self.rowPrefix + tree.folder.path, title: L("Worktree \(env.display(tree.folder))"), paths: [tree.folder],
                method: .command(tool: "git", arguments: Self.removal(of: tree.folder, in: tree.repository)),
                bytes: size.bytes, items: max(size.files, 1), stale: stale, modified: tree.lastUsed)
            return DeveloperRow(
                id: Self.rowPrefix + tree.folder.path,
                title: "\(tree.repository.lastPathComponent) · \(tree.branch ?? L("no branch"))",
                detail: Self.detail(tree, now: env.now()), evidence: env.display(tree.folder), layout: .twoLine, parts: [part],
                blocked: blocked, why: Self.why(tree),
                whatHappens: Self.whatHappens(tree))
        }
        return DeveloperGroup(id: .worktrees, rows: rows.sorted { ($0.totalBytes, $1.id) > ($1.totalBytes, $0.id) })
    }

    /// The one command Sauber gives git. git is told to count every file that is in no
    /// commit, whatever the user's settings hide, so it refuses a worktree with such a file.
    static func removal(of folder: URL, in repository: URL) -> [String] {
        ["-c", "status.showUntrackedFiles=all", "-C", repository.path, "worktree", "remove", folder.path]
    }

    // MARK: - Words

    static func whatHappens(_ tree: Worktree) -> String {
        let ignored = tree.ignoredFiles == 0
            ? L("The folder goes, and with it files git ignores there, such as .env.")
            : L("The folder goes, and with it \(tree.ignoredFiles) files and folders git ignores there, such as .env.")
        let stays = tree.branch == nil
            ? L("It is on no branch; its commits are on another branch and stay in the repository.")
            : L("The branch and its commits stay in the repository.")
        return [
            L("Sauber runs git worktree remove."), ignored, stays, L("git refuses if something in it changed since this scan."),
        ].joined(separator: Localization.gap)
    }

    /// "Merged into main · nothing unsaved · used 3 months ago"
    static func detail(_ tree: Worktree, now: Date) -> String {
        let main = tree.mainBranch.map { $0.hasPrefix("origin/") ? String($0.dropFirst(7)) : $0 }
        // A repository that shows no main branch gets sentences of its own: the name is not
        // put into one sentence in pieces.
        var merged: String = switch (tree.landed, tree.isMerged) {
        case (.squashed?, _): main.map { L("merged into \($0) by squash") } ?? L("merged into the main branch by squash")
        case (.contained?, _): main.map { L("\($0) already has everything in it") } ?? L("the main branch already has everything in it")
        case (.noChanges?, _): L("no changes of its own")
        case (.undone?, _): main.map { L("merged by squash, changed in \($0) since") } ?? L("merged by squash, changed in the main branch since")
        case (_, true?): main.map { L("merged into \($0)") } ?? L("merged into the main branch")
        case (_, false?):
            main.map { L("\(tree.commitsAhead) commits not in \($0)") } ?? L("\(tree.commitsAhead) commits not in the main branch")
        case (_, nil): L("not known whether merged")
        }
        if tree.isMerged == false, tree.landed == nil, tree.upstreamGone { merged += ", " + L("remote branch deleted") }
        let unsaved: String = switch tree.unsavedFiles {
        case 0?: L("nothing unsaved")
        case let n?: L("\(n) unsaved files")
        case nil: L("unsaved work not known")
        }
        let used = tree.lastUsed.map { L("used \(MaintenanceText.ago($0, now: now))") } ?? L("last use not known")
        // What keeps it from being removed comes first, where a narrow row still shows it.
        var parts = tree.unsavedFiles == 0 ? [merged, unsaved, used] : [unsaved, merged, used]
        if tree.unsavedFiles == 0, let operation = tree.operation { parts.insert(L("\(operation) in progress"), at: 0) }
        if tree.unsavedFiles == 0, tree.operation == nil, tree.looseCommits { parts[0] = L("its commits are on no branch") }
        let line = parts.joined(separator: " · ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    static func why(_ tree: Worktree) -> String {
        if tree.unsavedFiles != 0 {
            return L("It has changes that are in no commit. Removing it would lose them, so Sauber leaves it alone. Commit or discard them first.")
        }
        if let operation = tree.operation {
            return L("\(operation) was started there and never finished. Removing the folder would throw that away, so Sauber leaves it alone. Finish or abort it first.")
        }
        if tree.looseCommits {
            return L("It is on no branch, and its last commit is on no branch either. Removing the folder would leave that commit where git deletes it in time, so Sauber leaves it alone. Put a branch on it first.")
        }
        let select = L("Sauber selects it once it has been left alone for a day.")
        switch tree.landed {
        case .squashed?:
            return L("The main branch has one commit with exactly the changes of this branch: it was merged by squash. Nothing in it is unsaved.") + Localization.gap + select
        case .contained?:
            return L("Merging this branch into the main branch would change nothing there: the main branch already has everything in it. Nothing in it is unsaved.") + Localization.gap + select
        case .noChanges?:
            return L("Its commits add up to no change at all, and nothing in it is unsaved.") + Localization.gap + select
        case .undone?:
            return L("It was merged by squash, but the main branch has since taken that back or changed it, so the branch still differs. Its commits stay in the repository when the folder goes. Sauber does not select it for you.")
        case .merged?, .rebased?, nil:
            break
        }
        if tree.isMerged == true {
            return L("Everything in its branch is in the main branch already and nothing in it is unsaved.") + Localization.gap + select
        }
        let gone = tree.upstreamGone
            ? Localization.gap + L("Its branch on the remote was deleted, which often means it was merged or given up, but git cannot tell which.") : ""
        return L("Nothing in it is unsaved, and its commits stay in the repository when the folder goes. The branch is not merged, so Sauber does not select it for you.") + gone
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

    private static func ask(_ git: URL, in folder: URL, _ arguments: [String], environment: [String: String]? = nil) async -> ProcessOutput? {
        try? await ProcessRunner.run(
            git, ["-C", folder.path, "--no-optional-locks", "-c", "core.fsmonitor=false"] + arguments,
            environment: environment, timeout: 30)
    }

    /// One line of git's answer, or nil when git failed or said nothing.
    private static func line(_ git: URL, in folder: URL, _ arguments: [String], environment: [String: String]? = nil) async -> String? {
        guard let out = await ask(git, in: folder, arguments, environment: environment), out.ok else { return nil }
        let text = out.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// More commits than this between a branch and the main branch, and the two checks for
    /// a squash merge are not tried: they would take too long.
    static let squashLimit = 100_000

    /// Where git may write while it is asked about squash merges. The two checks make a
    /// commit and a tree to compare with; both go to a folder of Sauber's own that is thrown
    /// away afterwards, and the repository is only read.
    struct Scratch {
        let folder: URL
        let environment: [String: String]

        init?(repository: URL, git: URL) async {
            guard let common = await WorktreeScanner.line(git, in: repository, ["rev-parse", "--git-common-dir"]) else { return nil }
            let objects = URL(fileURLWithPath: common, relativeTo: repository).standardizedFileURL.appendingPathComponent("objects")
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sauber-git-" + UUID().uuidString)
            guard FSScan.isFolder(objects), (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
                return nil
            }
            var environment = ProcessRunner.defaultEnvironment
            environment["GIT_OBJECT_DIRECTORY"] = folder.path
            environment["GIT_ALTERNATE_OBJECT_DIRECTORIES"] = objects.path
            // A commit needs a name on it, and a Mac without one set would make git refuse.
            for key in ["GIT_AUTHOR_NAME", "GIT_COMMITTER_NAME"] { environment[key] = "Sauber" }
            for key in ["GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL"] { environment[key] = "sauber@localhost" }
            self.folder = folder
            self.environment = environment
        }

        func remove() { try? FileManager.default.removeItem(at: folder) }
    }

    /// Whether a branch that is not an ancestor of the main branch, and whose commits are
    /// not there one by one, has landed there anyway. Nil when it has not.
    static func landedAnotherWay(_ folder: URL, main: String, git: URL, scratch: Scratch?) async -> Worktree.Landed? {
        guard let base = await line(git, in: folder, ["merge-base", main, "HEAD"]) else { return nil }
        if let same = await ask(git, in: folder, ["diff", "--quiet", base, "HEAD"]), same.status == 0 { return .noChanges }
        guard let scratch,
              let between = await line(git, in: folder, ["rev-list", "--count", "\(base)..\(main)"]).flatMap({ Int($0) }),
              between <= squashLimit
        else { return nil }

        // All of the branch as one commit on top of where it started. `git cherry` then says
        // whether the main branch has a commit with the same change.
        var squashed = false
        if let commit = await line(git, in: folder, ["commit-tree", "HEAD^{tree}", "-p", base, "-m", "squash"], environment: scratch.environment),
           let answer = await line(git, in: folder, ["cherry", main, commit], environment: scratch.environment) {
            squashed = answer.hasPrefix("-")
        }
        // What merging the branch into the main branch would give. The same tree as the main
        // branch has now: everything is there already. Exit 1 is a conflict, which says nothing.
        var merge: Bool?
        if let result = await ask(git, in: folder, ["merge-tree", "--write-tree", main, "HEAD"], environment: scratch.environment),
           result.status == 0, let tree = result.text.split(whereSeparator: \.isNewline).first,
           let now = await line(git, in: folder, ["rev-parse", main + "^{tree}"]) {
            merge = tree == now
        }
        if squashed { return merge == false ? .undone : .squashed }
        return merge == true ? .contained : nil
    }

    /// The folder git keeps its notes on a worktree in: ".git/worktrees/<name>".
    static func adminFolder(_ folder: URL) -> URL? {
        guard let pointer = try? String(contentsOf: folder.appendingPathComponent(".git"), encoding: .utf8),
              pointer.hasPrefix("gitdir:")
        else { return nil }
        return URL(fileURLWithPath: pointer.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: folder)
    }

    /// What git is in the middle of in a worktree, or nil. A worktree that was left during a
    /// rebase or a bisect looks clean and sits on an old commit, as a merged one does.
    static func operation(in folder: URL) -> String? {
        guard let admin = adminFolder(folder) else { return nil }
        let marks = [
            ("rebase-merge", L("A rebase")), ("rebase-apply", L("A rebase")), ("MERGE_HEAD", L("A merge")),
            ("CHERRY_PICK_HEAD", L("A cherry-pick")), ("REVERT_HEAD", L("A revert")), ("BISECT_LOG", L("A bisect")),
        ]
        return marks.first { FSScan.exists(admin.appendingPathComponent($0.0)) }?.1
    }

    /// The worktrees of one repository other than its own folder, with what git says of each.
    static func worktrees(of repository: URL, git: URL) async -> [Worktree] {
        guard let list = await ask(git, in: repository, ["worktree", "list", "--porcelain"]), list.ok else { return [] }
        let main = await mainBranch(of: repository, git: git)
        let scratch = main == nil ? nil : await Scratch(repository: repository, git: git)
        defer { scratch?.remove() }
        var trees: [Worktree] = []
        // The first on the list is the repository's own folder.
        for entry in parse(list.text).dropFirst() where !entry.isPrunable && FSScan.isFolder(entry.folder) {
            if Task.isCancelled { break }
            var tree = Worktree(
                repository: repository, folder: entry.folder, branch: entry.branch, mainBranch: main, isMerged: nil,
                commitsAhead: 0, unsavedFiles: nil, isLocked: entry.isLocked, lastUsed: lastUsed(entry.folder))
            // Every file that is in no commit counts, whatever the user's settings hide
            // (status.showUntrackedFiles=no). What git ignores is listed too, and told apart.
            if let status = await ask(git, in: entry.folder, ["status", "--porcelain", "--untracked-files=all", "--ignored=matching"]), status.ok {
                let lines = status.text.split(whereSeparator: \.isNewline)
                tree.ignoredFiles = lines.filter { $0.hasPrefix("!!") }.count
                tree.unsavedFiles = lines.count - tree.ignoredFiles
            }
            tree.operation = operation(in: entry.folder)
            if entry.branch == nil {
                // On no branch: its commit must be on some branch or tag, or it goes with the folder.
                let holder = await ask(git, in: entry.folder, ["for-each-ref", "--contains", "HEAD", "--count=1"])
                tree.looseCommits = !(holder?.ok == true && !holder!.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else if let branch = entry.branch,
                      let track = await ask(git, in: entry.folder, ["for-each-ref", "--format=%(upstream:track)", "refs/heads/" + branch]), track.ok {
                tree.upstreamGone = track.text.contains("[gone]")
            }
            if let main {
                if let inside = await ask(git, in: entry.folder, ["merge-base", "--is-ancestor", "HEAD", main]), inside.status <= 1 {
                    tree.isMerged = inside.status == 0
                    if inside.status == 0 { tree.landed = .merged }
                }
                // Merged by rebasing or cherry-picking: other commits with the same changes.
                if tree.isMerged == false, let left = await ask(git, in: entry.folder, ["cherry", main, "HEAD"]), left.ok {
                    tree.commitsAhead = left.text.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("+") }.count
                    tree.isMerged = tree.commitsAhead == 0
                    if tree.commitsAhead == 0 { tree.landed = .rebased }
                }
                // Merged as one commit (squash), or there in some other way.
                if tree.isMerged == false, let how = await landedAnotherWay(entry.folder, main: main, git: git, scratch: scratch) {
                    tree.landed = how
                    tree.isMerged = how != .undone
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
        guard let admin = adminFolder(folder) else { return nil }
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
