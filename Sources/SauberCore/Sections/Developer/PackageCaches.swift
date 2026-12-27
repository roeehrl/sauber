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
    /// For a folder that holds more than the cache: which things in it, by name, are cache.
    /// Only those are removed.
    var removesOnly: (@Sendable (String) -> Bool)?
    var why: String
    var whatHappens: String

    /// The caches Sauber knows, in the order the screen lists them. The rows end up
    /// biggest first.
    static let all: [PackageCacheRule] = [
        PackageCacheRule(
            id: "gradle", title: "Gradle", defaultFolder: "~/.gradle/caches",
            requiresClosedApps: ["com.google.android.studio", "com.jetbrains.intellij", "com.jetbrains.intellij.ce"],
            why: L("Downloaded dependencies and build caches. Gradle fetches them again on the next build."),
            whatHappens: L("Running Gradle daemons are stopped, then the folder is emptied. Android Studio has to be closed.")),
        PackageCacheRule(
            id: "uv", title: "uv", tool: "uv", locate: ["cache", "dir"], defaultFolder: "~/.cache/uv",
            clean: ["cache", "clean"],
            why: L("Wheels and source builds uv downloaded. It fetches them again when an environment needs them."),
            whatHappens: L("uv empties its own cache.")),
        PackageCacheRule(
            id: "go", title: L("Go build cache"), tool: "go", locate: ["env", "GOCACHE"],
            defaultFolder: "~/Library/Caches/go-build", clean: ["clean", "-cache"],
            why: L("Compiled packages from earlier builds. The next build compiles them again."),
            whatHappens: L("Go empties its own build cache.")),
        PackageCacheRule(
            id: "cocoapods", title: "CocoaPods", tool: "pod", defaultFolder: "~/Library/Caches/CocoaPods",
            clean: ["cache", "clean", "--all"],
            why: L("Pods downloaded for earlier installs. `pod install` downloads them again."),
            whatHappens: L("CocoaPods empties its own cache.")),
        PackageCacheRule(
            id: "pnpm", title: L("pnpm store"), tool: "pnpm", locate: ["store", "path"],
            defaultFolder: "~/Library/pnpm/store", clean: ["store", "prune"],
            why: L("Packages in the store that no project links to any more. pnpm downloads them again if one does."),
            whatHappens: L("pnpm removes the packages nothing uses. Packages your projects use stay.")),
        PackageCacheRule(
            id: "playwright", title: L("Playwright browsers"), defaultFolder: "~/Library/Caches/ms-playwright",
            removesOnly: PlaywrightBuilds.isBuild,
            why: L("Browser builds Playwright downloaded for tests. `playwright install` downloads them again."),
            whatHappens: L("The browser builds are removed. Saved sessions and browser profiles beside them stay.")),
        PackageCacheRule(
            id: "npm", title: "npm", tool: "npm", locate: ["config", "get", "cache"], subfolder: "_cacache",
            defaultFolder: "~/.npm/_cacache",
            clean: ["cache", "clean", "--force"],
            why: L("Package downloads npm keeps to save time. It downloads them again when needed."),
            whatHappens: L("npm empties its own cache.")),
        PackageCacheRule(
            id: "cargo", title: L("Cargo registry"), defaultFolder: "~/.cargo/registry/cache",
            why: L("Downloaded crate archives. Cargo downloads them again on the next build. Installed programs and toolchains are not touched."),
            whatHappens: L("The folder is emptied.")),
        PackageCacheRule(
            id: "yarn", title: "Yarn", tool: "yarn", locate: ["cache", "dir"],
            defaultFolder: "~/Library/Caches/Yarn", clean: ["cache", "clean"],
            why: L("Package downloads Yarn keeps to save time. It downloads them again when needed."),
            whatHappens: L("Yarn empties its own cache.")),
        PackageCacheRule(
            id: "bun", title: "Bun", tool: "bun", locate: ["pm", "cache"],
            defaultFolder: "~/.bun/install/cache", clean: ["pm", "cache", "rm"],
            why: L("Package downloads Bun keeps to save time. It downloads them again when needed."),
            whatHappens: L("Bun empties its own cache.")),
    ]
}

/// The browser builds in `~/Library/Caches/ms-playwright`. Playwright keeps the sessions and
/// signed-in profiles of its command line there as well, so a build is told by its name:
/// "chromium-1260", "chromium_headless_shell-1260", "webkit_mac14_arm64_special-2251".
enum PlaywrightBuilds {
    private static let programs = ["chromium", "firefox", "webkit", "ffmpeg"]

    static func isBuild(_ name: String) -> Bool {
        guard let dash = name.lastIndex(of: "-") else { return false }
        let revision = name[name.index(after: dash)...], program = name[..<dash]
        guard !revision.isEmpty, revision.allSatisfy({ ("0"..."9").contains($0) }) else { return false }
        return programs.contains { program == $0 || program.hasPrefix($0 + "_") } && !program.contains("-")
    }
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
        // What of the folder is cache, when not all of it is.
        let removed = rule.removesOnly.map { isCache in
            FSScan.children(folder).filter {
                isCache($0.lastPathComponent) && FSScan.isFolder($0) && !exclusions.touches($0)
                    && PathSafety(env: env).isSafe($0, method: .delete) && !FolderContents.holdsBrowserProfile($0)
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }

        let blocked = rule.requiresClosedApps.first { env.isRunning($0) }.map { L("\(DeveloperApps.name($0)) is open") }

        // What the clean frees. Most caches go whole; pnpm keeps what is in use.
        let measure = rule.id == "pnpm" ? Self.unreferenced(in: folder)
            : (removed ?? [folder]).reduce(FSMeasure.zero) { var m = $0; m.add(FSScan.measure($1)); return m }
        guard measure.bytes > 0 else { return nil }

        let part: DeveloperPart
        let evidence: String
        if usesTool, let tool = rule.tool, let clean = rule.clean {
            // The command would not know about an excluded folder.
            guard !exclusions.touches(folder) else { return nil }
            let method = CleanMethod.command(tool: tool, arguments: clean)
            part = DeveloperPart(
                id: "packages." + rule.id, title: rule.title, paths: [folder], method: method, bytes: measure.bytes,
                items: max(measure.files, 1), modified: measure.newest, requiresClosedApps: rule.requiresClosedApps)
            evidence = method.commandLine ?? env.display(folder)
        } else if let removed {
            part = DeveloperPart(
                id: "packages." + rule.id, title: rule.title, paths: removed, method: .delete, bytes: measure.bytes,
                items: max(measure.files, 1), modified: measure.newest, requiresClosedApps: rule.requiresClosedApps)
            evidence = env.display(folder)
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
            id: "packages." + rule.id, title: rule.title, detail: evidence,
            evidence: removed?.map(env.display).joined(separator: "\n"), parts: [part], safe: true,
            blocked: blocked, why: rule.why,
            whatHappens: usesTool || rule.tool == nil ? rule.whatHappens : L("The folder is emptied."))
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
}
