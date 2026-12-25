import Foundation

/// Finds what coding agents and model tools leave in the home folder, in three rows:
/// caches and logs (rebuilt on demand, selected), model downloads (your call) and session
/// history (holds data, never selected).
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
        CacheFolder(path: "~/.cache/codex-runtimes", title: "Codex runtimes", closed: [DeveloperApps.codex], program: "codex"),
        CacheFolder(path: "~/.cache/claude", title: "Claude update downloads"),
        CacheFolder(path: "~/.cache/antigravity", title: "Antigravity update downloads"),
        CacheFolder(path: "~/.cache/opencode", title: "OpenCode downloads", program: "opencode"),
        CacheFolder(path: "~/.local/share/opencode/log", title: "OpenCode logs"),
        CacheFolder(path: "~/.claude/debug", title: "Claude Code debug logs"),
        CacheFolder(path: "~/.codex/log", title: "Codex logs"),
        CacheFolder(path: "~/.copilot/logs", title: "Copilot logs"),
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
    ]

    /// How many of the newest versions stay besides the one in use.
    static let versionsKept = 2

    /// Downloaded models. The folders beside them (`~/.cache/huggingface/token`, Ollama's
    /// keys) hold sign-ins and are not listed.
    static let modelFolders: [(path: String, shown: String)] = [
        ("~/.cache/huggingface/hub", "~/.cache/huggingface"),
        ("~/.cache/huggingface/xet", "~/.cache/huggingface"),
        ("~/.ollama/models", "~/.ollama/models"),
        ("~/.lmstudio/models", "~/.lmstudio/models"),
    ]

    /// Where agents keep transcripts of past sessions and what they changed in them.
    static let sessionFolders: [(path: String, shown: String)] = [
        ("~/.claude/projects", "~/.claude"),
        ("~/.claude/file-history", "~/.claude"),
        ("~/.claude/todos", "~/.claude"),
        ("~/.codex/sessions", "~/.codex"),
        ("~/.codex/archived_sessions", "~/.codex"),
        ("~/.gemini/tmp", "~/.gemini"),
        ("~/.gemini/history", "~/.gemini"),
        ("~/.gemini/antigravity/conversations", "~/.gemini"),
        ("~/.gemini/antigravity/brain", "~/.gemini"),
        ("~/.gemini/antigravity-cli/conversations", "~/.gemini"),
        ("~/.gemini/antigravity-cli/brain", "~/.gemini"),
    ]

    init(context: AppContext, running: [String]?) {
        self.context = context
        self.running = running
    }

    private var exclusions: RuleEvaluator {
        RuleEvaluator(env: context.env, exclusions: context.settings.value.exclusions)
    }

    func scan(progress: @escaping @Sendable (String) -> Void) async -> [DeveloperRow] {
        progress("~/.cache")
        async let caches = cachesRow()
        async let models = modelsRow()
        async let sessions = sessionsRow()
        return await [caches, models, sessions].compactMap { $0 }
    }

    // MARK: - Caches and logs

    /// The old versions in a version folder: everything but the version the command points
    /// at, the newest few, and any version a running program was started from. When the
    /// running programs cannot be listed, or the command points elsewhere, nothing is offered.
    func oldVersions(_ folder: VersionFolder) -> [URL] {
        let env = context.env
        let dir = env.expand(folder.path)
        guard FSScan.isFolder(dir), let running else { return [] }
        // The command has to point into this folder. If it does not, Sauber cannot tell
        // which version is in use, and offers none.
        let inUse = env.expand(folder.link).resolvingSymlinksInPath().path
        guard inUse.hasPrefix(dir.resolvingSymlinksInPath().path + "/") else { return [] }
        // A version is a file or a folder named after its number. Anything else is not one.
        let versions = FSScan.children(dir).filter { url in
            guard let first = url.lastPathComponent.first, first.isNumber else { return false }
            return !FSScan.isSymlink(url)
        }
        let dated = versions.map { url -> (url: URL, date: Date) in
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return (url, date ?? .distantFuture)
        }.sorted { $0.date > $1.date }
        return dated.dropFirst(Self.versionsKept).map(\.url).filter { url in
            let path = url.resolvingSymlinksInPath().path
            if inUse == path || inUse.hasPrefix(path + "/") { return false }
            return !RunningCommands.uses(url, in: running)
        }
    }

    func cachesRow() async -> DeveloperRow? {
        let env = context.env
        let settings = context.settings.value
        let safety = PathSafety(env: env)
        var parts: [DeveloperPart] = []
        var shown: [String] = []

        for folder in Self.cacheFolders {
            let url = env.expand(folder.path)
            guard FSScan.isFolder(url), !exclusions.isExcluded(url), safety.isSafe(url, method: .deleteContents) else { continue }
            // What a running agent is using is left out of the scan altogether.
            if folder.closed.contains(where: env.isRunning) { continue }
            if let program = folder.program {
                guard let running, !RunningCommands.hasProgram(program, in: running),
                      !RunningCommands.uses(url, in: running)
                else { continue }
            }
            let measure = FSScan.measure(url)
            guard measure.bytes > 0, measure.files > 0 else { continue }
            parts.append(DeveloperPaths.emptying(
                url, id: "ai.caches:" + folder.path, title: folder.title, measure: measure, settings: settings,
                requiresClosedApps: folder.closed))
            shown.append(folder.path)
        }

        for folder in Self.versionFolders {
            let old = oldVersions(folder).filter { !exclusions.isExcluded($0) && safety.isSafe($0, method: settings.cacheMethod) }
            guard !old.isEmpty else { continue }
            let measures = await FSScan.measure(all: old)
            let measure = measures.reduce(FSMeasure.zero) { var m = $0; m.add($1); return m }
            guard measure.bytes > 0 else { continue }
            parts.append(DeveloperPart(
                id: "ai.caches:" + folder.path, title: "Old versions of \(folder.title)", paths: old,
                method: settings.cacheMethod, bytes: measure.bytes, items: max(measure.files, old.count),
                modified: measure.newest))
            shown.append(folder.path)
        }

        guard !parts.isEmpty else { return nil }
        return DeveloperRow(
            id: "ai.caches", title: "Agent caches and logs", detail: shown.joined(separator: " "), parts: parts,
            why: "Downloaded runtimes, old versions left by updates and log files. The agents fetch what they need again.",
            whatHappens: "The folders are emptied and old versions are removed. Conversations, settings and sign-ins are not touched.")
    }

    // MARK: - Model downloads

    func modelsRow() async -> DeveloperRow? {
        let env = context.env
        let settings = context.settings.value
        let safety = PathSafety(env: env)
        var parts: [DeveloperPart] = []
        var shown: [String] = []
        for folder in Self.modelFolders {
            let url = env.expand(folder.path)
            guard FSScan.isFolder(url), !exclusions.isExcluded(url), safety.isSafe(url, method: .deleteContents) else { continue }
            let measure = FSScan.measure(url)
            guard measure.bytes > 0, measure.files > 0 else { continue }
            parts.append(DeveloperPaths.emptying(
                url, id: "ai.models:" + folder.path, title: "Models in \(folder.path)", measure: measure, settings: settings))
            if !shown.contains(folder.shown) { shown.append(folder.shown) }
        }
        guard !parts.isEmpty else { return nil }
        return DeveloperRow(
            id: "ai.models", title: "Model downloads", detail: shown.joined(separator: " "), parts: parts, safe: false,
            why: "Models can be downloaded again, but that takes a while, so this is your call.",
            whatHappens: "The downloaded models are removed. Access tokens and keys are not touched.")
    }

    // MARK: - Session history

    func sessionsRow() async -> DeveloperRow? {
        let env = context.env
        let safety = PathSafety(env: env)
        var parts: [DeveloperPart] = []
        var shown: [String] = []
        for folder in Self.sessionFolders {
            let url = env.expand(folder.path)
            guard FSScan.isFolder(url), !exclusions.isExcluded(url), safety.isSafe(url, method: .trash) else { continue }
            let measure = FSScan.measure(url)
            guard measure.bytes > 0, measure.files > 0 else { continue }
            // Conversations are the user's own: they go to the Trash, whatever the setting
            // for caches says.
            parts.append(DeveloperPart(
                id: "ai.sessions:" + folder.path, title: "Sessions in \(folder.path)", paths: [url], method: .trash,
                bytes: measure.bytes, items: max(measure.files, 1), modified: measure.newest))
            if !shown.contains(folder.shown) { shown.append(folder.shown) }
        }
        guard !parts.isEmpty else { return nil }
        return DeveloperRow(
            id: "ai.sessions", title: "Session history", detail: shown.joined(separator: " "), parts: parts,
            holdsData: true,
            why: "Transcripts of past agent sessions and the file versions they kept. Nothing recreates a conversation.",
            whatHappens: "The session folders go to the Trash, so you can put them back.")
    }
}
