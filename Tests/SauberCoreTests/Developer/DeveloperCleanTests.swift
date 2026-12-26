import Foundation
import Testing
@testable import SauberCore

/// Cleans on fixtures. Everything removed here is in the test's own temporary folder.
@Suite struct DeveloperCleanTests {
    /// A home folder with something in most areas: caches, an old and an active project,
    /// DerivedData and agent sessions.
    static func fixture() throws -> DeveloperFixture {
        let fx = try DeveloperFixture()
        try fx.file(".npm/_cacache/content-v2/aa/one", bytes: 40_000)
        try fx.file("Library/Caches/ms-playwright/chromium-1140/chrome", bytes: 40_000)
        try fx.file(".cargo/registry/cache/index/serde.crate", bytes: 40_000)
        try fx.file(".cargo/bin/rg", bytes: 40_000)
        try fx.file("Library/Developer/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab/Build/app", bytes: 40_000)

        try fx.file("git/old/package.json")
        try fx.file("git/old/src/index.js")
        try fx.file("git/old/node_modules/dep/index.js", bytes: 40_000)
        try fx.age("git/old", days: 90)
        try fx.file("git/active/package.json")
        try fx.file("git/active/src/index.js")
        try fx.file("git/active/node_modules/dep/index.js", bytes: 40_000)

        try fx.file(".claude/debug/latest.txt", bytes: 20_000)
        try fx.file(".claude/projects/-Users-you-git-old/session.jsonl", bytes: 30_000)
        try fx.file(".cache/huggingface/hub/models--org--name/blobs/abc", bytes: 30_000)
        return fx
    }

    @Test func theDefaultSelectionRemovesWhatRebuildsItselfAndNothingElse() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        #expect(report.areasWithFindings == 4)
        #expect(report.totals.safeBytes > 0 && report.totals.reviewBytes > 0)

        let summary = await DeveloperCleaner(context: context).clean(report, selection: report.defaultSelection())
        #expect(summary.outcomes.allSatisfy { $0.failures.isEmpty && $0.skipped == nil })
        #expect(summary.freedBytes >= 200_000)
        #expect(summary.freedBytes == report.totals.safeBytes)
        #expect(summary.removedItems == report.totals.items)

        // Caches are emptied; their folders stay.
        #expect(fx.children(".npm/_cacache").isEmpty)
        #expect(fx.children("Library/Caches/ms-playwright").isEmpty)
        #expect(fx.children(".cargo/registry/cache").isEmpty)
        #expect(fx.children("Library/Developer/Xcode/DerivedData").isEmpty)
        #expect(fx.children(".claude/debug").isEmpty)
        // The stale build folder is gone, its project is not.
        #expect(!fx.exists("git/old/node_modules"))
        #expect(fx.exists("git/old/src/index.js"))
        #expect(fx.exists("git/old/package.json"))
        // Left alone: the project in use, installed programs, models, conversations.
        #expect(fx.exists("git/active/node_modules/dep/index.js"))
        #expect(fx.exists(".cargo/bin/rg"))
        #expect(fx.exists(".cache/huggingface/hub/models--org--name/blobs/abc"))
        #expect(fx.exists(".claude/projects/-Users-you-git-old/session.jsonl"))

        // The clean is in the log, path by path.
        let entry = try #require(await context.log.entries().first { $0.kind == .clean })
        #expect(entry.title == "Clean Developer")
        #expect(entry.details.contains { $0.path == "~/git/old/node_modules" })

        // A scan afterwards finds only what was left on purpose.
        let after = await DeveloperScanner(context: context).scan()
        #expect(after.totals.safeBytes == 0)
        #expect(after.row("build.nodeModules")?.totalBytes ?? 0 >= 40_000)
    }

    @Test func aDryRunChangesNothingAndSaysWhatItWouldFree() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let summary = await DeveloperCleaner(context: context).clean(report, selection: report.defaultSelection(), dryRun: true)
        #expect(summary.dryRun)
        #expect(summary.freedBytes == report.totals.safeBytes)
        #expect(fx.exists(".npm/_cacache/content-v2/aa/one"))
        #expect(fx.exists("git/old/node_modules/dep/index.js"))
        #expect(await context.log.entries().isEmpty)
    }

    @Test func everythingAlsoTakesTheBuildFoldersOfProjectsInUse() async throws {
        let fx = try Self.fixture()
        let context = fx.context { $0.developerScope = .everything }
        let report = await DeveloperScanner(context: context).scan()
        #expect(report.scope == .everything)
        _ = await DeveloperCleaner(context: context).clean(report, selection: report.defaultSelection())
        #expect(!fx.exists("git/old/node_modules"))
        #expect(!fx.exists("git/active/node_modules"))
        #expect(fx.exists("git/active/src/index.js"))
        // Still not selected, whatever the scope.
        #expect(fx.exists(".cache/huggingface/hub/models--org--name/blobs/abc"))
        #expect(fx.exists(".claude/projects/-Users-you-git-old/session.jsonl"))
    }

    @Test func derivedDataStaysWhileXcodeIsOpen() async throws {
        let fx = try Self.fixture()
        // Xcode was closed during the scan and is open by the time of the clean.
        let report = await DeveloperScanner(context: fx.context()).scan()
        let open = fx.context(running: ["com.apple.dt.Xcode"])
        let summary = await DeveloperCleaner(context: open).clean(report, selection: ["xcode.derivedData": .all])
        #expect(summary.freedBytes == 0)
        #expect(summary.outcomes.first?.skipped == "Xcode is open")
        #expect(fx.exists("Library/Developer/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab/Build/app"))
    }

    @Test func simulatorsAreRemovedBySimctlAndOnlyTheStaleOnes() async throws {
        let fx = try XcodeScanTests.simulatorFixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let devices = "Library/Developer/CoreSimulator/Devices"
        let summary = await DeveloperCleaner(context: context).clean(report, selection: report.defaultSelection())

        let deletes = fx.calls("xcrun").filter { $0.hasPrefix("simctl delete") }
        #expect(Set(deletes) == ["simctl delete \(XcodeScanTests.old)", "simctl delete \(XcodeScanTests.neverBooted)"])
        #expect(!fx.exists("\(devices)/\(XcodeScanTests.old)"))
        #expect(fx.exists("\(devices)/\(XcodeScanTests.recent)"))
        #expect(fx.exists("\(devices)/\(XcodeScanTests.booted)"))
        #expect(fx.exists("\(devices)/\(XcodeScanTests.unavailable)"))
        #expect(summary.freedBytes >= 60_000)
        #expect(summary.outcomes.count == 2)
    }

    @Test func aToolCleansItsOwnCache() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".npm/_cacache/content-v2/aa/one", bytes: 40_000)
        try fx.file(".npm/_logs/debug.log", bytes: 4_000)
        try fx.tool("npm", """
        if [ "$*" = 'config get cache' ]; then echo '\(fx.url(".npm").path)'; exit 0; fi
        echo "$*" >> "$LOG"
        if [ "$*" = 'cache clean --force' ]; then rm -rf '\(fx.url(".npm/_cacache").path)'/*; fi
        """)
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let summary = await DeveloperCleaner(context: context).clean(report, selection: report.defaultSelection())
        #expect(fx.calls("npm") == ["cache clean --force"])
        #expect(summary.freedBytes >= 40_000)
        #expect(fx.children(".npm/_cacache").isEmpty)
        #expect(fx.exists(".npm/_logs/debug.log"))
    }

    @Test func gradleStaysWhileADaemonRunsThatCannotBeStopped() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".gradle/caches/modules-2/files-2.1/a.jar", bytes: 50_000)
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let daemon = "/usr/bin/java -cp gradle-launcher.jar \(RunningCommands.gradleDaemonMarker) 9.0"

        let cleaner = DeveloperCleaner(context: context, runningCommands: { [daemon] })
        let summary = await cleaner.clean(report, selection: report.defaultSelection())
        #expect(summary.freedBytes == 0)
        #expect(summary.outcomes.first?.skipped?.contains("Gradle daemon") == true)
        #expect(fx.exists(".gradle/caches/modules-2/files-2.1/a.jar"))

        // Not knowing is treated the same way.
        let blind = DeveloperCleaner(context: context, runningCommands: { nil })
        let unknown = await blind.clean(report, selection: report.defaultSelection())
        #expect(unknown.freedBytes == 0)
        #expect(fx.exists(".gradle/caches/modules-2/files-2.1/a.jar"))
    }

    @Test func gradleDaemonsAreStoppedBeforeTheCacheIsEmptied() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".gradle/caches/modules-2/files-2.1/a.jar", bytes: 50_000)
        try fx.tool("gradle", "echo \"$*\" >> \"$LOG\"")
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let daemon = "/usr/bin/java -cp gradle-launcher.jar \(RunningCommands.gradleDaemonMarker) 9.0"

        // Running at first, gone once `gradle --stop` was called.
        let answers = Answers<[String]?>([[daemon], []])
        let cleaner = DeveloperCleaner(context: context, runningCommands: { await answers.next() })
        let summary = await cleaner.clean(report, selection: report.defaultSelection())
        #expect(fx.calls("gradle") == ["--stop"])
        #expect(summary.freedBytes >= 50_000)
        #expect(fx.children(".gradle/caches").isEmpty)

        // A daemon of another Gradle version does not listen: the cache stays.
        try fx.file(".gradle/caches/modules-2/files-2.1/b.jar", bytes: 50_000)
        let again = await DeveloperScanner(context: context).scan()
        var stubborn = DeveloperCleaner(context: context, runningCommands: { [daemon] })
        stubborn.daemonWait = .milliseconds(300)
        #expect(again.partsInUse.isEmpty)
        let second = await stubborn.clean(again, selection: again.defaultSelection())
        #expect(second.freedBytes == 0)
        #expect(second.outcomes.first?.skipped == "A Gradle daemon is still running")
        #expect(fx.exists(".gradle/caches/modules-2/files-2.1/b.jar"))
    }

    @Test func sessionsGoToTheTrashAndCanBePutBack() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        // Only because the test, like a user, selects the row.
        let summary = await DeveloperCleaner(context: context).clean(report, selection: ["ai.sessions": .all])
        #expect(summary.outcomes.allSatisfy { $0.failures.isEmpty })
        #expect(!fx.exists(".claude/projects"))
        #expect(fx.exists(".Trash/projects/-Users-you-git-old/session.jsonl"))
        let item = try #require(await context.journal.restorable().first)
        try await context.journal.putBack(item.id)
        #expect(fx.exists(".claude/projects/-Users-you-git-old/session.jsonl"))
    }

    @Test func derivedDataStaysDuringACommandLineBuild() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let build = "/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -scheme App build"
        let cleaner = DeveloperCleaner(context: context, runningCommands: { [build] })
        let summary = await cleaner.clean(report, selection: ["xcode.derivedData": .all])
        #expect(summary.outcomes.first?.skipped == "xcodebuild is running")
        #expect(fx.exists("Library/Developer/Xcode/DerivedData/App-abcdefghijklmnopqrstuvwxyzab/Build/app"))
    }

    @Test func aDryRunOfAPruneCountsOnlyWhatItWouldRemove() async throws {
        let fx = try DeveloperFixture()
        let used = try fx.file("Library/pnpm/store/v11/files/aa/used", bytes: 64_000)
        try fx.file("Library/pnpm/store/v11/files/bb/unused", bytes: 32_000)
        try fx.folder("git/app/node_modules/pkg")
        try FileManager.default.linkItem(at: used, to: fx.url("git/app/node_modules/pkg/index.js"))
        try fx.tool("pnpm", "if [ \"$*\" = 'store path' ]; then echo '\(fx.url("Library/pnpm/store/v11").path)'; exit 0; fi\necho \"$*\" >> \"$LOG\"")
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let dry = await DeveloperCleaner(context: context).clean(report, selection: report.defaultSelection(), dryRun: true)
        #expect(dry.freedBytes == report.totals.safeBytes)
        #expect(dry.freedBytes >= 32_000 && dry.freedBytes < 64_000)
        #expect(fx.calls("pnpm").isEmpty)
    }

    @Test func gradleStaysWhileAndroidStudioIsOpen() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".gradle/caches/modules-2/files-2.1/a.jar", bytes: 50_000)
        let report = await DeveloperScanner(context: fx.context()).scan()
        let open = fx.context(running: ["com.google.android.studio"])
        let summary = await DeveloperCleaner(context: open).clean(report, selection: ["packages.gradle": .all])
        #expect(summary.freedBytes == 0)
        #expect(summary.outcomes.first?.skipped == "Android Studio is open")
        #expect(fx.exists(".gradle/caches/modules-2/files-2.1/a.jar"))
    }

    @Test func anAgentThatStartedSinceTheScanKeepsItsFiles() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".cache/codex-runtimes/codex-primary-runtime/bin/node", bytes: 60_000)
        try fx.file(".claude/debug/latest.txt", bytes: 20_000)
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        #expect(report.row("ai.caches")?.parts.count == 2)

        let cleaner = DeveloperCleaner(context: context, runningCommands: { ["/usr/local/bin/codex exec"] })
        let summary = await cleaner.clean(report, selection: report.defaultSelection())
        #expect(fx.exists(".cache/codex-runtimes/codex-primary-runtime/bin/node"))
        #expect(fx.children(".claude/debug").isEmpty)
        #expect(summary.outcomes.contains { $0.skipped == "codex is running" })
        #expect(summary.freedBytes >= 20_000 && summary.freedBytes < 60_000)
    }

    @Test func whatDockerFreedIsAskedOfDocker() async throws {
        let fx = try DeveloperFixture()
        let before = fx.base.appendingPathComponent("before.json"), after = fx.base.appendingPathComponent("after.json")
        let details = fx.base.appendingPathComponent("details.json"), detailsAfter = fx.base.appendingPathComponent("details-after.json")
        try Data(ContainerTests.details.utf8).write(to: details)
        try Data(#"{"Images":[],"Containers":[],"Volumes":[],"BuildCache":[]}"#.utf8).write(to: detailsAfter)
        try Data(ContainerTests.summary.utf8).write(to: before)
        let inspected = fx.base.appendingPathComponent("inspect.json")
        try Data(ContainerTests.inspected.utf8).write(to: inspected)
        try Data("""
        {"Active":"14","Reclaimable":"19MB (1%)","Size":"11.5GB","TotalCount":"15","Type":"Images"}
        {"Active":"10","Reclaimable":"0B (0%)","Size":"2kB","TotalCount":"10","Type":"Containers"}
        {"Active":"7","Reclaimable":"1.301GB (6%)","Size":"19.1GB","TotalCount":"29","Type":"Local Volumes"}
        {"Active":"0","Reclaimable":"0B","Size":"0B","TotalCount":"0","Type":"Build Cache"}
        """.utf8).write(to: after)
        // The stand-in answers with the "after" figures once a prune was run.
        let pruned = fx.base.appendingPathComponent("pruned")
        try fx.tool("docker", """
        echo "$*" >> "$LOG"
        case "$*" in
          'context inspect'*) echo 'unix:///var/run/docker.sock'; exit 0;;
          'system df --format json') if [ -e '\(pruned.path)' ]; then cat '\(after.path)'; else cat '\(before.path)'; fi; exit 0;;
          'system df -v --format json') if [ -e '\(pruned.path)' ]; then cat '\(detailsAfter.path)'; else cat '\(details.path)'; fi; exit 0;;
          'container inspect'*) cat '\(inspected.path)'; exit 0;;
          *prune*|'container rm'*|'image rm'*) touch '\(pruned.path)'; exit 0;;
        esac
        exit 64
        """)
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        var selection = report.defaultSelection()
        #expect(selection["containers.images"] == .all)
        #expect(selection["containers.volumes"] == DeveloperSelection.nothing)
        // The rest only because the test, like a user, selects it.
        #expect(selection["containers.neverStarted"] == .all)
        selection["containers.taggedImages"] = .all
        selection["containers.old"] = .all

        let dry = await DeveloperCleaner(context: context).clean(report, selection: selection, dryRun: true)
        #expect(dry.freedBytes == 12_000_000 + 20_000_000 + 1_200_000)
        #expect(!fx.calls("docker").contains { $0.contains("prune") || $0.contains(" rm ") })

        let summary = await DeveloperCleaner(context: context).clean(report, selection: selection)
        let prunes = fx.calls("docker").filter { $0.contains("prune") || $0.contains(" rm ") }
        #expect(prunes == ["image prune -f", "image rm shop:3", "container rm cc33", "container rm bb22"])
        #expect(summary.freedBytes == 12_000_000 + 20_000_000 + 1_200_000)
        #expect(summary.outcomes.allSatisfy { $0.failures.isEmpty && $0.skipped == nil })
    }

    @Test func onlyTheVolumesThatWereFoundAreRemoved() async throws {
        let fx = try DeveloperFixture()
        let summaryFile = fx.base.appendingPathComponent("df.json"), details = fx.base.appendingPathComponent("dfv.json")
        try Data(ContainerTests.summary.utf8).write(to: summaryFile)
        try Data(ContainerTests.details.utf8).write(to: details)
        let inspected = fx.base.appendingPathComponent("inspect.json")
        try Data(ContainerTests.inspected.utf8).write(to: inspected)
        try fx.tool("docker", """
        case "$*" in
          'context inspect'*) echo 'unix:///var/run/docker.sock'; exit 0;;
          'context ls'*) exit 64;;
          'container inspect'*) cat '\(inspected.path)'; exit 0;;
          'system df --format json') cat '\(summaryFile.path)'; exit 0;;
          'system df -v --format json') cat '\(details.path)'; exit 0;;
        esac
        echo "$*" >> "$LOG"
        """)
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        // Removing the containers first leaves their own volumes without one. Those were never
        // shown, so nothing may be run that takes whatever is unused by then.
        _ = await DeveloperCleaner(context: context).clean(
            report, selection: ["containers.old": .all, "containers.volumes": .all])
        #expect(fx.calls("docker") == ["container rm bb22", "volume rm 4a5d"])
    }

    @Test func uvKeepsItsCacheWhileItRuns() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".cache/uv/wheels-v6/a.whl", bytes: 20_000)
        try fx.tool("uv", "echo \"$*\" >> \"$LOG\"\nif [ \"$1 $2\" = 'cache dir' ]; then echo '\(fx.url(".cache/uv").path)'; fi")
        let context = fx.context()
        let idle = await DeveloperScanner(context: context, runningCommands: { ["/usr/bin/uvular serve"] }).scan()
        #expect(idle.defaultSelection()["packages.uv"] == .all)
        for command in ["uv run pytest -q", "/opt/homebrew/bin/uvx ruff check"] {
            let busy = await DeveloperScanner(context: context, runningCommands: { [command] }).scan()
            #expect(busy.row("packages.uv")?.blocked == "In use", "\(command)")
            // Started after the scan.
            let summary = await DeveloperCleaner(context: context, runningCommands: { [command] })
                .clean(idle, selection: ["packages.uv": .all])
            #expect(summary.outcomes.first?.skipped?.hasSuffix("is running") == true, "\(command)")
        }
        #expect(!fx.calls("uv").contains("cache clean"))
    }

    @Test func aRepositoryCheckedOutSinceTheScanKeepsItsBuildFolder() async throws {
        let fx = try DeveloperFixture()
        try fx.file("git/py/pyproject.toml")
        try fx.file("git/py/.venv/pyvenv.cfg")
        try fx.file("git/py/.venv/bin/python", bytes: 20_000)
        try fx.age("git/py", days: 90)
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        #expect(report.defaultSelection()["build.venv"] == .all)
        try fx.file("git/py/.venv/src/foo/.git/HEAD")
        try fx.age("git/py", days: 90)
        let summary = await DeveloperCleaner(context: context).clean(report, selection: ["build.venv": .all])
        #expect(summary.outcomes.first?.skipped == "it has a source code repository in it")
        #expect(fx.exists("git/py/.venv/src/foo/.git/HEAD"))
    }

    @Test func modelsStayWhileTheProgramThatRunsThemIsOpen() async throws {
        let fx = try AIToolTests.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let summary = await DeveloperCleaner(context: context, runningCommands: { ["/opt/homebrew/bin/ollama serve"] })
            .clean(report, selection: ["ai.models": .all])
        #expect(summary.outcomes.contains { $0.skipped == "ollama is running" })
        #expect(fx.exists(".ollama/models/blobs/sha256-abc"))
        #expect(fx.children(".cache/huggingface/hub").isEmpty)
    }

    @Test func nothingSelectedRemovesNothing() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let summary = await DeveloperCleaner(context: context).clean(report, selection: [:])
        #expect(summary.outcomes.isEmpty)
        #expect(fx.exists(".npm/_cacache/content-v2/aa/one"))
        #expect(await context.log.entries().isEmpty)
    }

    @Test func aSimulatorBootedSinceTheScanIsNotDeleted() async throws {
        let fx = try XcodeScanTests.simulatorFixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        // The listing now says every device runs.
        let listing = fx.base.appendingPathComponent("devices.json")
        let text = try String(contentsOf: listing, encoding: .utf8)
        try Data(text.replacingOccurrences(of: "\"Shutdown\"", with: "\"Booted\"").utf8).write(to: listing)
        let summary = await DeveloperCleaner(context: context).clean(report, selection: report.defaultSelection())
        #expect(summary.outcomes.count == 2)
        #expect(summary.outcomes.allSatisfy { $0.skipped == "it is running" })
        #expect(!fx.calls("xcrun").contains { $0.hasPrefix("simctl delete") })
    }

    @Test func aSimulatorUsedSinceTheScanStaysEvenWhenItIsUnavailable() async throws {
        let fx = try XcodeScanTests.simulatorFixture(unavailableUsedDaysAgo: 90)
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let id = "xcode.simulators." + XcodeScanTests.unavailable
        #expect(report.row("xcode.simulators")?.parts.first { $0.id == id }?.stale == true)
        // Booted and shut down again under another Xcode, which this one does not know.
        let listing = fx.base.appendingPathComponent("devices.json")
        let text = try String(contentsOf: listing, encoding: .utf8)
        let now = ISO8601DateFormatter().string(from: Date())
        let changed = text.replacingOccurrences(
            of: "\"lastUsedAt\": \"[^\"]*\"", with: "\"lastUsedAt\": \"\(now)\"", options: .regularExpression)
        try Data(changed.utf8).write(to: listing)
        let summary = await DeveloperCleaner(context: context).clean(report, selection: ["xcode.simulators": .stale])
        #expect(summary.outcomes.first { $0.id == id }?.skipped == "it was used since the scan")
        #expect(fx.exists("Library/Developer/CoreSimulator/Devices/\(XcodeScanTests.unavailable)"))
    }

    @Test func aBuildFolderSomethingRunsFromStays() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let server = "node \(fx.url("git/old/node_modules/.bin/serve").path) --port 80"
        let busy = await DeveloperCleaner(context: context, runningCommands: { [server] })
            .clean(report, selection: ["build.nodeModules": .stale])
        #expect(busy.outcomes.first?.skipped == "a program runs from it")
        // A program that works in the project folder counts as well.
        let folder = fx.url("git/old").path + "/"
        let shell = await DeveloperCleaner(context: context, runningCommands: { [folder] })
            .clean(report, selection: ["build.nodeModules": .stale])
        #expect(shell.outcomes.first?.skipped == "its project is in use")
        // So does not knowing.
        let blind = await DeveloperCleaner(context: context, runningCommands: { nil })
            .clean(report, selection: ["build.nodeModules": .stale])
        #expect(blind.freedBytes == 0)
        #expect(fx.exists("git/old/node_modules/dep/index.js"))
    }

    @Test func aProjectWorkedOnSinceTheScanKeepsItsBuildFolder() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        try fx.file("git/old/package.json", bytes: 100)
        let summary = await DeveloperCleaner(context: context).clean(report, selection: ["build.nodeModules": .stale])
        #expect(summary.outcomes.first?.skipped == "its project changed since the scan")
        #expect(fx.exists("git/old/node_modules/dep/index.js"))
    }

    @Test func aCacheARunningProgramUsesStays() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let browser = fx.url("Library/Caches/ms-playwright/chromium-1140/chrome").path + " --headless"
        let report = await DeveloperScanner(context: context, runningCommands: { [browser] }).scan()
        #expect(report.row("packages.playwright")?.blocked == "In use")
        #expect(report.defaultSelection()["packages.playwright"] == DeveloperSelection.nothing)
        #expect(report.row("packages.npm")?.blocked == nil)

        // Any of the builds counts, not only the first.
        try fx.file("Library/Caches/ms-playwright/webkit-2200/Playwright", bytes: 40_000)
        let second = fx.url("Library/Caches/ms-playwright/webkit-2200/Playwright").path
        let other = await DeveloperScanner(context: context, runningCommands: { [second] }).scan()
        #expect(other.row("packages.playwright")?.blocked == "In use")

        // Started after the scan.
        let earlier = await DeveloperScanner(context: context).scan()
        let summary = await DeveloperCleaner(context: context, runningCommands: { [browser] })
            .clean(earlier, selection: ["packages.playwright": .all])
        #expect(summary.outcomes.first?.skipped == "a running program uses it")
        #expect(fx.exists("Library/Caches/ms-playwright/chromium-1140/chrome"))
    }

    @Test func sessionsStayWhileTheirAgentRuns() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let summary = await DeveloperCleaner(context: context, runningCommands: { ["claude --resume"] })
            .clean(report, selection: ["ai.sessions": .all])
        #expect(summary.outcomes.first?.skipped == "claude is running")
        #expect(fx.exists(".claude/projects/-Users-you-git-old/session.jsonl"))
    }

    @Test func aFolderExcludedSinceTheScanStopsItsCommand() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".cache/uv/wheels-v6/a.whl", bytes: 20_000)
        try fx.tool("uv", "echo \"$*\" >> \"$LOG\"\nif [ \"$1 $2\" = 'cache dir' ]; then echo '\(fx.url(".cache/uv").path)'; fi")
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        context.settings.update { $0.exclusions = ["~/.cache/uv/wheels-v6"] }
        let summary = await DeveloperCleaner(context: context).clean(report, selection: report.defaultSelection())
        #expect(summary.outcomes.first?.skipped == "an exclusion in Settings protects ~/.cache/uv")
        #expect(!fx.calls("uv").contains("cache clean"))
    }

    @Test func commandLinesAreSearchedByWholePaths() {
        let text = CommandText(["node /p/app-two/server.js", "/P/Web/target/release/web"])
        #expect(!text.names(URL(fileURLWithPath: "/p/app")))
        #expect(text.names(URL(fileURLWithPath: "/p/app-two")))
        #expect(text.names(URL(fileURLWithPath: "/p/web/target")))
        #expect(!CommandText([]).names(URL(fileURLWithPath: "/p")))
        #expect(RunningCommands.relativePaths(in: ".venv/bin/python -m http.server ./x https://a/b", folder: "/p")
            == ["/p/.venv/bin/python", "/p/x"])
        #expect(RunningCommands.hasProgram("gemini", in: ["node /opt/homebrew/bin/gemini --yolo"]))
        #expect(RunningCommands.hasProgram("codex", in: ["/Users/you/Library/Application Support/Codex/codex"]))
        #expect(!RunningCommands.hasProgram("codex", in: ["/usr/bin/codexify"]))
    }

    @Test func aDaemonIsStoppedByTheGradleItsWrapperDownloaded() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".gradle/caches/modules-2/files-2.1/a.jar", bytes: 50_000)
        let log = fx.log("wrapper").path
        let gradle = try fx.file(
            ".gradle/wrapper/dists/gradle-8.9-bin/90cnw93/gradle-8.9/bin/gradle", text: "#!/bin/sh\necho \"$*\" >> '\(log)'\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gradle.path)
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let daemon = "/usr/bin/java -Xmx1g \(RunningCommands.gradleDaemonMarker) 8.9"
        let answers = Answers<[String]?>([[daemon], []])
        let summary = await DeveloperCleaner(context: context, runningCommands: { await answers.next() })
            .clean(report, selection: report.defaultSelection())
        #expect(fx.calls("wrapper") == ["--stop"])
        #expect(summary.freedBytes >= 50_000)
        #expect(fx.children(".gradle/caches").isEmpty)
        #expect(fx.exists(".gradle/wrapper/dists/gradle-8.9-bin/90cnw93/gradle-8.9/bin/gradle"))

        #expect(RunningCommands.gradleDaemons([daemon, daemon]).map(\.version) == ["8.9"])
        #expect(RunningCommands.gradleDaemons(["java \(RunningCommands.gradleDaemonMarker) ../../x"]).isEmpty)
    }

    @Test func aGradleBuildInProgressIsNotInterrupted() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".gradle/caches/modules-2/files-2.1/a.jar", bytes: 50_000)
        try fx.tool("gradle", "echo \"$*\" >> \"$LOG\"")
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let running = [
            "/usr/bin/java -jar /Users/you/git/app/gradle/wrapper/gradle-wrapper.jar assembleDebug",
            "/usr/bin/java \(RunningCommands.gradleDaemonMarker) 9.0",
        ]
        let summary = await DeveloperCleaner(context: context, runningCommands: { running })
            .clean(report, selection: report.defaultSelection())
        #expect(summary.outcomes.first?.skipped == "a Gradle build is running")
        #expect(fx.calls("gradle").isEmpty)
        #expect(fx.exists(".gradle/caches/modules-2/files-2.1/a.jar"))

        // During the scan it is shown, but not selected.
        let busy = await DeveloperScanner(context: context, runningCommands: { running }).scan()
        #expect(busy.row("packages.gradle")?.blocked == "In use")
        // Kotlin's daemon runs from the cache and may outlive Gradle's.
        let kotlin = "/usr/bin/java -cp \(fx.url(".gradle/caches").path)/modules-2/kotlin.jar org.jetbrains.kotlin.daemon.KotlinCompileDaemon"
        let late = await DeveloperCleaner(context: context, runningCommands: { [kotlin] })
            .clean(report, selection: report.defaultSelection())
        #expect(late.outcomes.first?.skipped == "a running program uses it")
    }
}
