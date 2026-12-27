import Foundation

/// Finds what coding agents and model tools leave in the home folder, in three rows:
/// caches and logs (rebuilt on demand, selected), model downloads and session history (both
/// can hold what exists nowhere else, never selected).
///
/// The lists below name exact folders. Anything that holds conversations, settings or
/// sign-ins is either in the session history row or not listed at all: `auth.json`,
/// `settings.json`, tokens and keys are never part of any row.
struct AIToolScanner: Sendable {
    let context: AppContext
    /// The command lines of running programs, or nil when they cannot be listed.
    let running: [String]?

    /// Folders that only hold what an agent downloads or writes for itself.
    struct CacheFolder: Sendable {
        var path: String
        var title: String
        /// Apps that must be closed, by bundle ID.
        var closed: [String] = []
        /// A command-line program that must not be running.
        var program: String?
    }

    static let cacheFolders: [CacheFolder] = [
        CacheFolder(path: "~/.cache/codex-runtimes", title: L("Codex runtimes"), closed: [DeveloperApps.codex], program: "codex"),
        CacheFolder(path: "~/.cache/claude", title: L("Claude update downloads")),
        CacheFolder(path: "~/.cache/antigravity", title: L("Antigravity update downloads")),
        CacheFolder(path: "~/.cache/opencode", title: L("OpenCode downloads"), program: "opencode"),
        CacheFolder(path: "~/.local/share/opencode/log", title: L("OpenCode logs")),
        CacheFolder(path: "~/.claude/debug", title: L("Claude Code debug logs")),
        CacheFolder(path: "~/.codex/log", title: L("Codex logs")),
        CacheFolder(path: "~/.copilot/logs", title: L("Copilot logs")),
        CacheFolder(path: "~/.gemini/antigravity-cli/log", title: L("Antigravity logs")),
    ]

    /// Folders where an agent keeps one file or folder per installed version. Updates
    /// leave the old ones behind.
    struct VersionFolder: Sendable {
        var path: String
        var title: String
        /// The command in `~/.local/bin` that points at the version in use.
        var link: String
    }

    static let versionFolders: [VersionFolder] = [
        VersionFolder(path: "~/.local/share/claude/versions", title: "Claude Code", link: "~/.local/bin/claude"),
        VersionFolder(path: "~/.local/share/cursor-agent/versions", title: "Cursor Agent", link: "~/.local/bin/cursor-agent"),
        VersionFolder(path: "~/.codex/packages/standalone/releases", title: "Codex", link: "~/.local/bin/codex"),
    ]

    /// How many of the newest versions stay besides the one in use.
    static let versionsKept = 2

    /// Downloaded models. Ollama and LM Studio keep models the user made or imported in the
    /// same folders. The folders beside them (`~/.cache/huggingface/token`, Ollama's keys)
    /// hold sign-ins and are not listed. The programs must not be running when a folder is
    /// emptied.
    static let modelFolders: [(path: String, shown: String, programs: [String])] = [
        ("~/.cache/huggingface/hub", "~/.cache/huggingface", []),
        ("~/.cache/huggingface/xet", "~/.cache/huggingface", []),
        ("~/.ollama/models", "~/.ollama/models", ["ollama"]),
        ("~/.lmstudio/models", "~/.lmstudio/models", ["LM Studio"]),
    ]

    /// Where agents keep transcripts of past sessions and what they changed in them.
    /// The program that writes to a folder must not be running when it goes to the Trash.
    static let sessionFolders: [(path: String, shown: String, programs: [String])] = [
        ("~/.claude/projects", "~/.claude", ["claude"]),
        ("~/.claude/file-history", "~/.claude", ["claude"]),
        ("~/.claude/todos", "~/.claude", ["claude"]),
        ("~/.codex/sessions", "~/.codex", ["codex"]),
        ("~/.codex/archived_sessions", "~/.codex", ["codex"]),
        ("~/.gemini/tmp", "~/.gemini", ["gemini"]),
        ("~/.gemini/history", "~/.gemini", ["gemini"]),
        ("~/.gemini/antigravity/conversations", "~/.gemini", ["agy", "Antigravity"]),
        ("~/.gemini/antigravity/brain", "~/.gemini", ["agy", "Antigravity"]),
        ("~/.gemini/antigravity-cli/conversations", "~/.gemini", ["agy", "Antigravity"]),
        ("~/.gemini/antigravity-cli/brain", "~/.gemini", ["agy", "Antigravity"]),
    ]

    init(context: AppContext, running: [String]?) {
        self.context = context
        self.running = running
    }

    private var exclusions: DeveloperExclusions {
        DeveloperExclusions(env: context.env, settings: context.settings.value)
    }

    func scan(progress: @escaping @Sendable (String) -> Void) async -> [DeveloperRow] {
        progress("~/.cache")
        async let caches = cachesRow()
        async let models = modelsRow()
        async let sessions = sessionsRow()
        return await [caches, models, sessions].compactMap { $0 }
    }

    // MARK: - Caches and logs

    /// One installed version of an agent.
    private struct Installed {
        var url: URL
        var date: Date
        /// Links named after the version that lead into `url`. They go with it.
        var links: [URL] = []
    }

    /// The versions in a version folder: files or folders named after their number. Newer
    /// Claude Code keeps an app per version in `bundles` and a link beside it that leads
    /// into the app.
    private func installed(in dir: URL) -> [Installed] {
        func named(_ folder: URL) -> [URL] {
            FSScan.children(folder).filter { $0.lastPathComponent.first?.isNumber ?? false }
        }
        let top = named(dir)
        var found = (top + named(dir.appendingPathComponent("bundles"))).filter { !FSScan.isSymlink($0) }.map { url in
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return Installed(url: url, date: date ?? .distantFuture)
        }
        for link in top where FSScan.isSymlink(link) {
            let target = link.resolvingSymlinksInPath()
            if let i = found.firstIndex(where: { DeveloperPaths.isInside(target, $0.url.resolvingSymlinksInPath()) }) {
                found[i].links.append(link)
            }
        }
        return found.sorted { $0.date > $1.date }
    }

    /// The old versions in a version folder: everything but the version the command points
    /// at, the newest few, and any version a running program was started from. When the
    /// running programs cannot be listed, or the command points elsewhere, nothing is offered.
    func oldVersions(_ folder: VersionFolder) -> [URL] {
        let env = context.env
        let dir = env.expand(folder.path)
        guard FSScan.isFolder(dir), let running else { return [] }
        // The command has to point into this folder. If it does not, Sauber cannot tell
        // which version is in use, and offers none.
        let inUse = env.expand(folder.link).resolvingSymlinksInPath()
        guard inUse.path != dir.resolvingSymlinksInPath().path,
              DeveloperPaths.isInside(inUse, dir.resolvingSymlinksInPath())
        else { return [] }
        return installed(in: dir).dropFirst(Self.versionsKept).filter { version in
            !DeveloperPaths.isInside(inUse, version.url.resolvingSymlinksInPath())
                && !([version.url, version.url.resolvingSymlinksInPath()] + version.links)
                    .contains { RunningCommands.uses($0, in: running) }
        }.flatMap { [$0.url] + $0.links }
    }

    func cachesRow() async -> DeveloperRow? {
        let env = context.env
        let exclusions = self.exclusions
        let safety = PathSafety(env: env)
        var parts: [DeveloperPart] = []
        var shown: [String] = []

        for folder in Self.cacheFolders {
            let url = env.expand(folder.path)
            guard FSScan.isFolder(url), safety.isSafe(url, method: .deleteContents) else { continue }
            // Agents drive browsers too. A profile one is signed in with is not a download.
            if FolderContents.holdsBrowserProfile(url) { continue }
            // What a running agent is using is left out of the scan altogether.
            if folder.closed.contains(where: env.isRunning) { continue }
            if let program = folder.program {
                guard let running, !RunningCommands.hasProgram(program, in: running),
                      !RunningCommands.uses(url, in: running)
                else { continue }
            }
            guard let part = DeveloperPaths.emptying(
                url, id: "ai.caches:" + folder.path, title: folder.title, exclusions: exclusions,
                requiresClosedApps: folder.closed)
            else { continue }
            parts.append(part)
            shown.append(folder.path)
        }

        for folder in Self.versionFolders {
            let old = oldVersions(folder).filter { !exclusions.touches($0) && safety.isSafe($0, method: .delete) }
            guard !old.isEmpty else { continue }
            let measures = await FSScan.measure(all: old)
            let measure = measures.reduce(FSMeasure.zero) { var m = $0; m.add($1); return m }
            guard measure.bytes > 0 else { continue }
            parts.append(DeveloperPart(
                id: "ai.caches:" + folder.path, title: L("Old versions of \(folder.title)"), paths: old,
                method: .delete, bytes: measure.bytes, items: measures.reduce(0) { $0 + max($1.files, 1) },
                modified: measure.newest))
            shown.append(folder.path)
        }

        guard !parts.isEmpty else { return nil }
        return DeveloperRow(
            id: "ai.caches", title: L("Agent caches and logs"), detail: shown.joined(separator: " "), parts: parts,
            why: L("Downloaded runtimes, old versions left by updates and log files. The agents fetch what they need again."),
            whatHappens: L("The folders are emptied and old versions are removed. Conversations, settings and sign-ins are not touched."))
    }

    // MARK: - Model downloads

    static let modelsWhy =
        L("Models you downloaded can be downloaded again, which takes a while. Models you made or imported yourself are in the same folders, and nothing brings those back.")
    static let modelsWhatHappens =
        L("Every model in these folders is removed, the ones you made or imported too. Access tokens and keys are not touched.")

    func modelsRow() async -> DeveloperRow? {
        let env = context.env
        let safety = PathSafety(env: env)
        var parts: [DeveloperPart] = []
        var shown: [String] = []
        for folder in Self.modelFolders {
            let url = env.expand(folder.path)
            guard FSScan.isFolder(url), safety.isSafe(url, method: .deleteContents),
                  let part = DeveloperPaths.emptying(
                      url, id: "ai.models:" + folder.path, title: L("Models in \(folder.path)"), exclusions: exclusions)
            else { continue }
            parts.append(part)
            if !shown.contains(folder.shown) { shown.append(folder.shown) }
        }
        guard !parts.isEmpty else { return nil }
        return DeveloperRow(
            id: "ai.models", title: L("Model downloads"), detail: shown.joined(separator: " "), parts: parts,
            holdsData: true, why: Self.modelsWhy, whatHappens: Self.modelsWhatHappens)
    }

    // MARK: - Session history

    func sessionsRow() async -> DeveloperRow? {
        let env = context.env
        let safety = PathSafety(env: env)
        var parts: [DeveloperPart] = []
        var shown: [String] = []
        for folder in Self.sessionFolders {
            let url = env.expand(folder.path)
            guard FSScan.isFolder(url), !exclusions.touches(url), safety.isSafe(url, method: .trash) else { continue }
            let measure = FSScan.measure(url)
            guard measure.bytes > 0, measure.files > 0 else { continue }
            // Conversations are the user's own: they go to the Trash, whatever the setting
            // for caches says.
            parts.append(DeveloperPart(
                id: "ai.sessions:" + folder.path, title: L("Sessions in \(folder.path)"), paths: [url], method: .trash,
                bytes: measure.bytes, items: max(measure.files, 1), modified: measure.newest))
            if !shown.contains(folder.shown) { shown.append(folder.shown) }
        }
        guard !parts.isEmpty else { return nil }
        return DeveloperRow(
            id: "ai.sessions", title: L("Session history"), detail: shown.joined(separator: " "), parts: parts,
            holdsData: true,
            why: L("Transcripts of past agent sessions and the file versions they kept. Nothing recreates a conversation."),
            whatHappens: L("The session folders go to the Trash, so you can put them back."))
    }
}
