import Foundation

/// One package manager's cache, written down as data: where it is, which command of the
/// tool empties it, and what to say about it.
struct PackageCacheRule: Sendable {
    var id: String
    var title: String
    /// The tool that owns the cache, if it has a command for cleaning it.
    var tool: String?
    /// Arguments that make the tool print where its cache is.
    var locate: [String]?
    /// The part of the folder the tool names that its clean command empties, if not all of it.
    var subfolder: String?
    /// Where the cache is when the tool is not installed or does not say.
    var defaultFolder: String
    /// Arguments that make the tool clean its cache.
    var clean: [String]?
    var requiresClosedApps: [String] = []
    var why: String
    var whatHappens: String

    /// The caches Sauber knows, in the order the mockup lists them. The rows end up
    /// biggest first.
    static let all: [PackageCacheRule] = [
        PackageCacheRule(
            id: "gradle", title: "Gradle", defaultFolder: "~/.gradle/caches",
            requiresClosedApps: ["com.google.android.studio", "com.jetbrains.intellij", "com.jetbrains.intellij.ce"],
            why: "Downloaded dependencies and build caches. Gradle fetches them again on the next build.",
            whatHappens: "Running Gradle daemons are stopped, then the folder is emptied. Android Studio has to be closed."),
        PackageCacheRule(
            id: "uv", title: "uv", tool: "uv", locate: ["cache", "dir"], defaultFolder: "~/.cache/uv",
            clean: ["cache", "clean"],
            why: "Wheels and source builds uv downloaded. It fetches them again when an environment needs them.",
            whatHappens: "uv empties its own cache."),
        PackageCacheRule(
            id: "go", title: "Go build cache", tool: "go", locate: ["env", "GOCACHE"],
            defaultFolder: "~/Library/Caches/go-build", clean: ["clean", "-cache"],
            why: "Compiled packages from earlier builds. The next build compiles them again.",
            whatHappens: "Go empties its own build cache."),
        PackageCacheRule(
            id: "cocoapods", title: "CocoaPods", tool: "pod", defaultFolder: "~/Library/Caches/CocoaPods",
            clean: ["cache", "clean", "--all"],
            why: "Pods downloaded for earlier installs. `pod install` downloads them again.",
            whatHappens: "CocoaPods empties its own cache."),
        PackageCacheRule(
            id: "pnpm", title: "pnpm store", tool: "pnpm", locate: ["store", "path"],
            defaultFolder: "~/Library/pnpm/store", clean: ["store", "prune"],
            why: "Packages in the store that no project links to any more. pnpm downloads them again if one does.",
            whatHappens: "pnpm removes the packages nothing uses. Packages your projects use stay."),
        PackageCacheRule(
            id: "playwright", title: "Playwright browsers", defaultFolder: "~/Library/Caches/ms-playwright",
            why: "Browser builds Playwright downloaded for tests. `playwright install` downloads them again.",
            whatHappens: "The folder is emptied."),
        PackageCacheRule(
            id: "npm", title: "npm", tool: "npm", locate: ["config", "get", "cache"], subfolder: "_cacache",
            defaultFolder: "~/.npm/_cacache",
            clean: ["cache", "clean", "--force"],
            why: "Package downloads npm keeps to save time. It downloads them again when needed.",
            whatHappens: "npm empties its own cache."),
        PackageCacheRule(
            id: "cargo", title: "Cargo registry", defaultFolder: "~/.cargo/registry/cache",
            why: "Downloaded crate archives. Cargo downloads them again on the next build. Installed programs and toolchains are not touched.",
            whatHappens: "The folder is emptied."),
        PackageCacheRule(
            id: "homebrew", title: "Homebrew", tool: "brew", locate: ["--cache"],
            defaultFolder: "~/Library/Caches/Homebrew", clean: ["cleanup", "-s"],
            why: "Downloads and old versions Homebrew no longer needs. It downloads them again if a formula is reinstalled.",
            whatHappens: "Homebrew cleans up after itself."),
        PackageCacheRule(
            id: "yarn", title: "Yarn", tool: "yarn", locate: ["cache", "dir"],
            defaultFolder: "~/Library/Caches/Yarn", clean: ["cache", "clean"],
            why: "Package downloads Yarn keeps to save time. It downloads them again when needed.",
            whatHappens: "Yarn empties its own cache."),
        PackageCacheRule(
            id: "bun", title: "Bun", tool: "bun", locate: ["pm", "cache"],
            defaultFolder: "~/.bun/install/cache", clean: ["pm", "cache", "rm"],
            why: "Package downloads Bun keeps to save time. It downloads them again when needed.",
            whatHappens: "Bun empties its own cache."),
    ]
}

/// Finds the package managers' caches. A tool that is installed cleans its own cache; one
/// that is not falls back to emptying the folder. A cache that does not exist gives no row.
struct PackageCacheScanner: Sendable {
    let context: AppContext
    let tools: DeveloperTools

    init(context: AppContext) {
        self.context = context
        self.tools = DeveloperTools(env: context.env)
    }

    func scan(progress: @escaping @Sendable (String) -> Void) async -> [DeveloperRow] {
        let settings = context.settings.value
        let rules = PackageCacheRule.all
        let rows = await withTaskGroup(of: (Int, DeveloperRow?).self) { group in
            for (i, rule) in rules.enumerated() {
                group.addTask { (i, await self.row(rule, settings: settings, progress: progress)) }
            }
            var found = [DeveloperRow?](repeating: nil, count: rules.count)
            for await (i, row) in group { found[i] = row }
            return found.compactMap { $0 }
        }
        // Biggest first; rows of the same size keep the rules' order.
        return rows.enumerated()
            .sorted { $0.element.totalBytes != $1.element.totalBytes ? $0.element.totalBytes > $1.element.totalBytes : $0.offset < $1.offset }
            .map(\.element)
    }

    func row(_ rule: PackageCacheRule, settings: SauberSettings, progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DeveloperRow? {
        let env = context.env
        let exclusions = DeveloperExclusions(env: env, settings: settings)
        var usesTool = rule.clean != nil && (rule.tool.map(tools.has) ?? false)
        var folder = env.expand(rule.defaultFolder)
        if usesTool, let tool = rule.tool, let locate = rule.locate {
            if let named = await tools.folder(tool, locate) {
                folder = rule.subfolder.map { named.appendingPathComponent($0) } ?? named
            } else {
                // A tool that cannot say where its cache is (Yarn 4 outside a project) will
                // not clean it either. Then its usual folder is emptied instead.
                usesTool = false
            }
        }
        guard FSScan.isFolder(folder), !exclusions.covers(folder), isPlausibleCache(folder) else { return nil }
        progress(env.display(folder))

        let blocked = rule.requiresClosedApps.first { env.isRunning($0) }.map { "\(DeveloperApps.name($0)) is open" }

        // What the clean frees. Most caches go whole; pnpm and Homebrew keep what is in use.
        var measure = FSScan.measure(folder)
        var uninstalls = false
        switch rule.id {
        case "pnpm":
            measure = Self.unreferenced(in: folder)
        case "homebrew" where usesTool:
            guard let estimate = await homebrewEstimate() else { return nil }
            measure.bytes = estimate.bytes
            measure.files = estimate.items
            uninstalls = estimate.uninstalls
        default:
            break
        }
        guard measure.bytes > 0 else { return nil }

        let part: DeveloperPart
        let evidence: String
        if usesTool, let tool = rule.tool, let clean = rule.clean {
            // What is measured before and after the command. Homebrew also removes old
            // versions from its Cellar.
            var measured = [folder]
            if rule.id == "homebrew", let cellar = homebrewCellar() { measured.append(cellar) }
            // The command would not know about an excluded folder.
            guard !measured.contains(where: exclusions.touches) else { return nil }
            let method = CleanMethod.command(tool: tool, arguments: clean)
            part = DeveloperPart(
                id: "packages." + rule.id, title: rule.title, paths: measured, method: method, bytes: measure.bytes,
                items: max(measure.files, 1), modified: measure.newest, requiresClosedApps: rule.requiresClosedApps)
            evidence = method.commandLine ?? env.display(folder)
        } else {
            // Without the tool the folder itself is emptied, so it has to be a place Sauber
            // may clean.
            guard PathSafety(env: env).isSafe(folder, method: .deleteContents) else { return nil }
            // Projects can link into a pnpm store's "links" folder. Only pnpm knows which.
            if rule.id == "pnpm", Self.hasLinkedPackages(in: folder) { return nil }
            guard let emptied = DeveloperPaths.emptying(
                folder, id: "packages." + rule.id, title: rule.title, exclusions: exclusions, measure: measure,
                requiresClosedApps: rule.requiresClosedApps)
            else { return nil }
            part = emptied
            evidence = env.display(folder)
        }
        return DeveloperRow(
            id: "packages." + rule.id, title: rule.title, detail: evidence, parts: [part], safe: !uninstalls,
            blocked: blocked, why: rule.why,
            whatHappens: uninstalls
                ? "Homebrew cleans up after itself. It also uninstalls formulae that nothing else needs, so this is your call."
                : usesTool || rule.tool == nil ? rule.whatHappens : "The folder is emptied.")
    }

    /// Whether a folder can be a cache at all. A tool names the folder it was told to use,
    /// and its clean command removes all of it: with UV_CACHE_DIR set to the home folder,
    /// `uv cache clean` would empty that.
    func isPlausibleCache(_ folder: URL) -> Bool {
        let env = context.env
        let real = folder.resolvingSymlinksInPath()
        for url in [folder.standardizedFileURL, real] {
            for home in [env.home, env.home.resolvingSymlinksInPath()] {
                if DeveloperPaths.isInside(home, url) { return false }
            }
        }
        if DeveloperPaths.isInside(real, env.home.resolvingSymlinksInPath()) {
            return PathSafety(env: env).isSafe(folder, method: .deleteContents)
        }
        // Elsewhere, such as "/Volumes/Work/uv-cache": never a whole disk or top folder.
        return real.pathComponents.count >= 4
    }

    /// Whether a pnpm store holds packages that projects or global installs link to in
    /// place. The store has one folder per format version ("v11"); the tool names that one,
    /// the default folder is the one above it.
    static func hasLinkedPackages(in store: URL) -> Bool {
        ([store] + FSScan.children(store)).contains { !FSScan.children($0.appendingPathComponent("links")).isEmpty }
    }

    /// Where Homebrew keeps installed versions: beside the `bin` folder brew is in.
    private func homebrewCellar() -> URL? {
        guard let brew = context.env.tool("brew") else { return nil }
        let cellar = brew.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Cellar")
        return FSScan.isFolder(cellar) ? cellar : nil
    }

    /// The package files in a pnpm store that nothing links to: the ones `pnpm store prune`
    /// removes. A file in use is hard-linked into a project, so its link count is above one.
    /// Only the store's `files` folders count; its index is not what takes the space.
    static func unreferenced(in store: URL) -> FSMeasure {
        var m = FSMeasure()
        FSScan.walk(store) { e in
            if e.kind == .file, e.links == 1, e.path.contains("/files/") {
                m.bytes += e.bytes
                m.logicalBytes += e.logicalBytes
                m.files += 1
                m.newest = max(m.newest ?? e.modified, e.modified)
                m.oldest = min(m.oldest ?? e.modified, e.modified)
            }
            return .proceed
        }
        return m
    }

    struct HomebrewEstimate: Equatable {
        var bytes: Int64
        var items: Int
        /// It would also uninstall formulae that were only installed for another one.
        var uninstalls = false
    }

    /// What `brew cleanup -s` would free, asked of Homebrew itself with a dry run. Nil when
    /// it does not answer, in which case the row is left out.
    private func homebrewEstimate() async -> HomebrewEstimate? {
        guard let output = await tools.run("brew", ["cleanup", "-s", "--dry-run"], timeout: 60) else { return nil }
        return Self.parseHomebrewDryRun(output.text)
    }

    /// Reads "==> This operation would free approximately 230.3MB of disk space." Homebrew
    /// counts in 1024s.
    static func parseHomebrewDryRun(_ text: String) -> HomebrewEstimate? {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        let items = lines.filter { $0.hasPrefix("Would remove") }.count
        guard let line = lines.last(where: { $0.contains("would free approximately") }) else {
            // Nothing to remove prints nothing at all.
            return items == 0 ? HomebrewEstimate(bytes: 0, items: 0) : nil
        }
        let words = line.split(separator: " ").map(String.init)
        guard let i = words.firstIndex(of: "approximately"), i + 1 < words.count else { return nil }
        let figure = words[i + 1]
        let digits = figure.prefix { $0.isNumber || $0 == "." }
        guard let value = Double(digits) else { return nil }
        let factor: Double
        switch figure.dropFirst(digits.count).uppercased() {
        case "B": factor = 1
        case "KB": factor = 1024
        case "MB": factor = 1024 * 1024
        case "GB": factor = 1024 * 1024 * 1024
        case "TB": factor = 1024 * 1024 * 1024 * 1024
        default: return nil
        }
        return HomebrewEstimate(
            bytes: Int64((value * factor).rounded()), items: max(items, 1),
            uninstalls: lines.contains { $0.contains("Would autoremove") })
    }
}
