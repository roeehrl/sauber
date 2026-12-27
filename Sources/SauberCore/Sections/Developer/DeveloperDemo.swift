import Foundation

public extension DeveloperReport {
    /// The sample figures: 267.8 GB found in six areas, 164.7 GB of it selected,
    /// 961 items.
    static func demo() -> DeveloperReport {
        let home = URL(fileURLWithPath: "/Users/you")
        func url(_ path: String) -> URL { home.appendingPathComponent(path) }
        /// A size given in tenths of a gigabyte, so the sums come out exact.
        func gb(_ tenths: Int) -> Int64 { Int64(tenths) * 100_000_000 }
        /// "4 months ago", in the words the real rows use.
        let fourMonthsAgo = MaintenanceText.ago(Date(timeIntervalSince1970: 0), now: Date(timeIntervalSince1970: 125 * 86_400))

        func cache(
            _ id: String, _ title: String, _ evidence: String, _ tenths: Int, _ items: Int, folder: String,
            tool: String? = nil, arguments: [String] = [], closed: [String] = []
        ) -> DeveloperRow {
            let method: CleanMethod = tool.map { .command(tool: $0, arguments: arguments) } ?? .deleteContents
            return DeveloperRow(
                id: "packages." + id, title: title, detail: evidence,
                parts: [DeveloperPart(
                    id: "packages." + id, title: title, paths: [url(folder)], method: method, bytes: gb(tenths),
                    items: items, requiresClosedApps: closed)],
                why: L("A package manager's downloads. It fetches them again when a build needs them."),
                whatHappens: L("The cache is emptied."))
        }

        let packages = DeveloperGroup(id: .packageCaches, rows: [
            cache("gradle", "Gradle", "~/.gradle/caches", 146, 212, folder: ".gradle/caches",
                  closed: ["com.google.android.studio"]),
            cache("uv", "uv", "uv cache clean", 94, 96, folder: ".cache/uv", tool: "uv", arguments: ["cache", "clean"]),
            cache("playwright", L("Playwright browsers"), "~/Library/Caches/ms-playwright", 28, 6,
                  folder: "Library/Caches/ms-playwright"),
            cache("cargo", L("Cargo registry"), "~/.cargo/registry/cache", 17, 114, folder: ".cargo/registry/cache"),
        ])

        func docker(
            _ id: String, _ title: String, _ evidence: String, _ tenths: Int, _ items: Int, _ arguments: [String],
            why: String
        ) -> DeveloperRow {
            DeveloperRow(
                id: "containers." + id, title: title, detail: evidence,
                parts: [DeveloperPart(
                    id: "containers." + id, title: title, paths: [],
                    method: .command(tool: "docker", arguments: arguments), bytes: gb(tenths), items: items)],
                why: why, whatHappens: L("Docker removes them itself."))
        }

        let colima = DeveloperRow(
            id: "containers.colima", title: L("Stopped Colima profiles"), detail: "colima delete build e2e",
            parts: [
                DeveloperPart(
                    id: "containers.colima.build", title: L("Colima profile \("build")"),
                    paths: [url(".colima/_lima/colima-build"), url(".colima/_lima/_disks/colima-build")],
                    method: .command(tool: "colima", arguments: ["delete", "build", "--data", "-f"]),
                    bytes: gb(104), items: 6),
                DeveloperPart(
                    id: "containers.colima.e2e", title: L("Colima profile \("e2e")"),
                    paths: [url(".colima/_lima/colima-e2e"), url(".colima/_lima/_disks/colima-e2e")],
                    method: .command(tool: "colima", arguments: ["delete", "e2e", "--data", "-f"]),
                    bytes: gb(47), items: 9),
            ],
            holdsData: true,
            why: L("A stopped profile still has its virtual disk, with every image and volume in it."),
            whatHappens: L("Colima deletes the profile and its disk."))

        let containers = DeveloperGroup(id: .containers, rows: [
            docker("images", L("Unused images"), "docker image prune", 49, 22, ["image", "prune", "-f"],
                   why: L("Images without a tag that no container uses. Most are what a newer build of the same image left behind.")),
            docker("tests", L("Leftover test containers"), "docker container rm -v <id>", 4, 9,
                   ["container", "rm", "-v", "3f9a61c0d2b7", "a81c5e09f4d3"],
                   why: L("A test run made them (they carry the Testcontainers label) and did not clean up after itself. They stopped more than a day ago.")),
            DeveloperRow(
                id: "containers.old", title: L("Containers that stopped long ago"), detail: L("Last stopped \(fourMonthsAgo)"),
                evidence: "docker container rm 7c2e90ab41f6 e05d3a9b77c1\ndocker container rm 19bd4f6e2a08",
                parts: [
                    DeveloperPart(
                        id: "containers.old:project:shop", title: L("Project \("shop")"), paths: [],
                        method: .command(tool: "docker", arguments: ["container", "rm", "7c2e90ab41f6", "e05d3a9b77c1"]), bytes: gb(6), items: 2),
                    DeveloperPart(
                        id: "containers.old:19bd4f6e2a08", title: "importer", paths: [],
                        method: .command(tool: "docker", arguments: ["container", "rm", "19bd4f6e2a08"]), bytes: gb(2), items: 1),
                ],
                holdsData: true,
                why: L("They stopped more than \(30) days ago and Docker does not start them again by itself. A stopped container keeps the files that were written inside it, and you can start it again."),
                whatHappens: L("Docker removes exactly the containers that were found, by ID. Files written inside them are deleted too. Their images and volumes stay.")),
            colima,
        ])

        // Three worktrees agents left behind, whose branches are in main already, and one with work in it that is not saved.
        let now = Date(timeIntervalSince1970: 1_798_277_400)
        func worktree(
            _ repository: String, _ branch: String, _ tenths: Int, _ items: Int, landed: Worktree.Landed? = nil, ahead: Int = 0,
            unsaved: Int = 0, daysAgo: Int
        ) -> DeveloperRow {
            let name = "Projects/worktrees/\(repository)-\(branch.replacingOccurrences(of: "agent/", with: ""))"
            let folder = url(name)
            let tree = Worktree(
                repository: url("Projects/\(repository)"), folder: folder, branch: branch, mainBranch: "origin/main",
                isMerged: landed != nil, commitsAhead: ahead, unsavedFiles: unsaved, isLocked: false,
                lastUsed: now.addingTimeInterval(-Double(daysAgo) * 86_400), landed: landed, ignoredFiles: 2)
            let shown = "~/" + name
            return DeveloperRow(
                id: WorktreeScanner.rowPrefix + folder.path, title: "\(repository) · \(branch)",
                detail: WorktreeScanner.detail(tree, now: now), evidence: shown, layout: .twoLine,
                parts: [DeveloperPart(
                    id: WorktreeScanner.rowPrefix + folder.path, title: L("Worktree \(shown)"), paths: [folder],
                    method: .command(tool: "git", arguments: WorktreeScanner.removal(of: folder, in: tree.repository)),
                    bytes: gb(tenths), items: items, stale: landed != nil && unsaved == 0, modified: tree.lastUsed)],
                blocked: unsaved > 0 ? L("Unsaved work") : nil, why: WorktreeScanner.why(tree, days: 30),
                whatHappens: WorktreeScanner.whatHappens(tree))
        }
        let worktrees = DeveloperGroup(id: .worktrees, rows: [
            worktree("shop", "agent/new-checkout", 124, 150, landed: .merged, daysAgo: 95),
            worktree("shop", "agent/faster-search", 95, 110, landed: .squashed, daysAgo: 64),
            worktree("recipes", "agent/dark-mode", 68, 82, landed: .merged, daysAgo: 48),
            worktree("recipes", "agent/meal-planner", 14, 7, ahead: 4, unsaved: 3, daysAgo: 41),
        ])

        let devices = url("Library/Developer/CoreSimulator/Devices")
        let support = url("Library/Developer/Xcode/iOS DeviceSupport")
        // Nine devices nobody booted for two months, 28.9 GB, and six in use, 17.3 GB.
        let sizes = [61, 48, 42, 35, 31, 26, 20, 15, 11, 52, 41, 30, 22, 17, 11]
        let simulators = sizes.enumerated().map { i, tenths in
            let udid = String(format: "00000000-0000-4000-8000-%012d", i + 1)
            return DeveloperPart(
                id: "xcode.simulators." + udid, title: L("Simulator \(i + 1)"), paths: [devices.appendingPathComponent(udid)],
                method: .command(tool: "xcrun", arguments: ["simctl", "delete", udid]), bytes: gb(tenths), items: 1,
                stale: i < 9)
        }
        let xcode = DeveloperGroup(id: .xcode, rows: [
            DeveloperRow(
                id: "xcode.derivedData", title: "DerivedData", detail: L("Build products and indexes for \(23) projects"),
                evidence: "~/Library/Developer/Xcode/DerivedData", layout: .twoLine,
                parts: [DeveloperPart(
                    id: "xcode.derivedData", title: "DerivedData", paths: [url("Library/Developer/Xcode/DerivedData")],
                    method: .deleteContents, bytes: gb(74), items: 23, requiresClosedApps: ["com.apple.dt.Xcode"])],
                why: L("Xcode's build products and indexes. It rebuilds them the next time a project is opened."),
                whatHappens: L("The folder is emptied. Xcode has to be closed.")),
            DeveloperRow(
                id: "xcode.simulators", title: L("Simulators"), detail: L("\(String(9)) of \(15) devices not booted in \(String(60)) days"),
                evidence: "xcrun simctl delete <device>", layout: .twoLine,
                parts: simulators,
                showsTotal: true,
                why: L("Simulator devices nobody booted for two months. Xcode creates a new one in seconds."),
                whatHappens: L("Each device is removed with simctl, never by deleting its folder.")),
            DeveloperRow(
                id: "xcode.deviceSupport", title: L("Device support"), detail: L("\("iOS 26.1") symbols go; \("iOS 27.2") stays"),
                evidence: "~/Library/Developer/Xcode/iOS DeviceSupport", layout: .twoLine,
                parts: [
                    DeveloperPart(
                        id: "xcode.deviceSupport.26.1", title: L("\("iOS") \("26.1") device support"),
                        paths: [support.appendingPathComponent("iPhone18,2 26.1 (23B85)")], method: .delete,
                        bytes: gb(64), items: 1),
                    DeveloperPart(
                        id: "xcode.deviceSupport.27.2", title: L("\("iOS") \("27.2") device support"),
                        paths: [support.appendingPathComponent("iPhone18,2 27.2 (24C101)")], method: .delete,
                        bytes: gb(64), items: 1, stale: false),
                ],
                showsTotal: true,
                why: L("Debug symbols copied from a device. Xcode copies them again when that system version is connected."),
                whatHappens: L("Symbols for older system versions are removed. The newest of each platform stays unless you select it too.")),
        ])

        func build(
            _ id: String, _ title: String, _ count: String, folder: String, stale: Int, total: Int, staleItems: Int,
            freshItems: Int
        ) -> DeveloperRow {
            DeveloperRow(
                id: "build." + id, title: title, detail: count, evidence: title, layout: .bar,
                parts: [
                    DeveloperPart(
                        id: "build.\(id).stale", title: L("\(title) in projects untouched for \(30) days"),
                        paths: [url("Projects/idle/\(folder)")], method: .delete, bytes: gb(stale), items: staleItems),
                    DeveloperPart(
                        id: "build.\(id).fresh", title: L("\(title) in projects in use"),
                        paths: [url("Projects/current/\(folder)")], method: .delete, bytes: gb(total - stale), items: freshItems,
                        stale: false),
                ],
                freshIsSafe: true, showsTotal: true,
                why: L("Build output and installed dependencies. The next build or install puts them back."),
                whatHappens: L("The folders are deleted. Source files are not touched."))
        }

        let builds = DeveloperGroup(id: .buildFolders, rows: [
            build("target", "target", "Rust · " + L("\(10) projects"), folder: "target", stale: 229, total: 396, staleItems: 6, freshItems: 4),
            build("nodeModules", "node_modules", "Node · " + L("\(180) folders"), folder: "node_modules", stale: 224, total: 364, staleItems: 62, freshItems: 118),
            build("output", "build, dist", L("Mixed") + " · " + L("\(103) folders"), folder: "build", stale: 52, total: 158, staleItems: 21, freshItems: 82),
            build("venv", ".venv", "Python · " + L("\(43) environments"), folder: ".venv", stale: 71, total: 124, staleItems: 14, freshItems: 29),
        ])

        let ai = DeveloperGroup(id: .aiTools, rows: [
            DeveloperRow(
                id: "ai.caches", title: L("Agent caches and logs"), detail: L("runtimes, update leftovers, logs"),
                parts: [DeveloperPart(
                    id: "ai.caches", title: L("Agent caches and logs"),
                    paths: [url(".cache/codex-runtimes"), url(".local/share/claude/versions")], method: .deleteContents,
                    bytes: gb(19), items: 24)],
                why: L("Downloaded runtimes, old versions left by updates and log files. The agents fetch what they need again."),
                whatHappens: L("The folders are emptied. Conversations, settings and sign-ins are not touched.")),
            DeveloperRow(
                id: "ai.models", title: L("Model downloads"), detail: "~/.cache/huggingface",
                parts: [DeveloperPart(
                    id: "ai.models", title: L("Model downloads"), paths: [url(".cache/huggingface/hub")],
                    method: .deleteContents, bytes: gb(16), items: 38)],
                holdsData: true, why: AIToolScanner.modelsWhy, whatHappens: AIToolScanner.modelsWhatHappens),
            DeveloperRow(
                id: "ai.sessions", title: L("Session history"), detail: "~/.claude ~/.codex ~/.gemini",
                parts: [DeveloperPart(
                    id: "ai.sessions", title: L("Session history"),
                    paths: [url(".claude/projects"), url(".codex/sessions"), url(".gemini/tmp")], method: .trash,
                    bytes: gb(139), items: 2_840)],
                holdsData: true,
                why: L("Transcripts of past agent sessions. Nothing recreates a conversation."),
                whatHappens: L("The session folders go to the Trash, so you can put them back.")),
        ])

        return DeveloperReport(
            groups: [packages, containers, xcode, builds, worktrees, ai], scope: .staleOnly, staleBuildFolderDays: 30,
            staleSimulatorDays: 60)
    }
}
