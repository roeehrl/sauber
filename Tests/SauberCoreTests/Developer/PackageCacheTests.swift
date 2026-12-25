import Foundation
import Testing
@testable import SauberCore

@Suite struct PackageCacheTests {
    private func rows(_ fx: DeveloperFixture, _ context: AppContext) async -> [DeveloperRow] {
        await PackageCacheScanner(context: context).scan(progress: { _ in })
    }

    @Test func aCacheThatDoesNotExistGivesNoRow() async throws {
        let fx = try DeveloperFixture()
        try fx.folder(".npm/_cacache")   // there, but empty
        let found = await rows(fx, fx.context())
        #expect(found.isEmpty)
    }

    @Test func withoutTheToolTheFolderIsEmptied() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".npm/_cacache/content-v2/sha512/aa/one", bytes: 40_000)
        try fx.file("Library/Caches/ms-playwright/chromium-1140/chrome", bytes: 90_000)
        let found = await rows(fx, fx.context())

        #expect(found.map(\.title) == ["Playwright browsers", "npm"])   // biggest first
        let npm = try #require(found.first { $0.id == "packages.npm" })
        #expect(npm.detail == "~/.npm/_cacache")
        #expect(npm.parts.map(\.method) == [.deleteContents])
        #expect(npm.parts.first?.paths.map(\.path) == [fx.url(".npm/_cacache").path])
        #expect(npm.safe && !npm.holdsData)
        #expect(npm.defaultSelection(scope: .staleOnly) == .all)
        #expect(npm.totalBytes >= 40_000)
    }

    @Test func anInstalledToolCleansItsOwnCacheAndTheRowShowsTheCommand() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".npm/_cacache/index-v5/aa/one", bytes: 20_000)
        try fx.file("Library/Caches/go-build/00/abc-d", bytes: 20_000)
        try fx.file("Library/Caches/CocoaPods/Pods/Release/A/a.podspec", bytes: 20_000)
        try fx.tool("npm", "if [ \"$*\" = 'config get cache' ]; then echo '\(fx.url(".npm").path)'; fi")
        try fx.tool("go", "if [ \"$1 $2\" = 'env GOCACHE' ]; then echo '\(fx.url("Library/Caches/go-build").path)'; fi")
        try fx.tool("pod", "exit 0")
        let found = await rows(fx, fx.context())

        let npm = try #require(found.first { $0.id == "packages.npm" })
        #expect(npm.detail == "npm cache clean --force")
        // npm empties `_cacache` only; its logs and npx installs stay.
        #expect(npm.parts.first?.paths.map(\.path) == [fx.url(".npm/_cacache").path])
        #expect(npm.parts.first?.method == .command(tool: "npm", arguments: ["cache", "clean", "--force"]))
        let go = try #require(found.first { $0.id == "packages.go" })
        #expect(go.detail == "go clean -cache")
        #expect(go.parts.first?.paths.map(\.path) == [fx.url("Library/Caches/go-build").path])
        let pod = try #require(found.first { $0.id == "packages.cocoapods" })
        #expect(pod.detail == "pod cache clean --all")
    }

    @Test func theToolSaysWhereItsCacheIs() async throws {
        let fx = try DeveloperFixture()
        // Not where uv keeps its cache when nobody moved it.
        try fx.file("Caches/uv-elsewhere/wheels-v5/a.whl", bytes: 30_000)
        try fx.tool("uv", "if [ \"$1 $2\" = 'cache dir' ]; then echo '\(fx.url("Caches/uv-elsewhere").path)'; fi")
        let found = await rows(fx, fx.context())
        let uv = try #require(found.first { $0.id == "packages.uv" })
        #expect(uv.detail == "uv cache clean")
        #expect(uv.parts.first?.paths.map(\.path) == [fx.url("Caches/uv-elsewhere").path])
    }

    @Test func gradleWaitsForAndroidStudio() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".gradle/caches/modules-2/files-2.1/a.jar", bytes: 50_000)
        try fx.file(".gradle/wrapper/dists/gradle-9.0/gradle.zip", bytes: 50_000)

        let closed = await rows(fx, fx.context())
        let row = try #require(closed.first { $0.id == "packages.gradle" })
        #expect(row.detail == "~/.gradle/caches")
        #expect(row.blocked == nil)
        // Only the caches folder: the wrapper's Gradle downloads are not part of it.
        #expect(row.parts.first?.paths.map(\.path) == [fx.url(".gradle/caches").path])
        #expect(row.parts.first?.requiresClosedApps.contains("com.google.android.studio") == true)

        let open = await rows(fx, fx.context(running: ["com.google.android.studio"]))
        let blocked = try #require(open.first { $0.id == "packages.gradle" })
        #expect(blocked.blocked == "Android Studio is open")
        #expect(blocked.defaultSelection(scope: .everything) == DeveloperSelection.nothing)
    }

    @Test func cargoOffersOnlyTheRegistryCache() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".cargo/registry/cache/index.crates.io-1949cf8c6b5b557f/serde-1.0.0.crate", bytes: 30_000)
        try fx.file(".cargo/registry/src/index.crates.io-1949cf8c6b5b557f/serde-1.0.0/lib.rs", bytes: 30_000)
        try fx.file(".cargo/bin/ripgrep", bytes: 30_000)
        try fx.file(".rustup/toolchains/stable/bin/rustc", bytes: 30_000)
        let found = await rows(fx, fx.context())
        #expect(found.count == 1)
        let cargo = try #require(found.first)
        #expect(cargo.detail == "~/.cargo/registry/cache")
        let paths = found.flatMap(\.parts).flatMap(\.paths).map(\.path)
        #expect(paths == [fx.url(".cargo/registry/cache").path])
    }

    @Test func pnpmCountsOnlyWhatNoProjectUses() async throws {
        let fx = try DeveloperFixture()
        let used = try fx.file("Library/pnpm/store/v10/files/aa/used", bytes: 64_000)
        try fx.file("Library/pnpm/store/v10/files/bb/unused", bytes: 32_000)
        try fx.file("Library/pnpm/store/v10/index/aa/used.json", bytes: 4_000)
        try fx.folder("git/app/node_modules/pkg")
        try FileManager.default.linkItem(at: used, to: fx.url("git/app/node_modules/pkg/index.js"))

        let measure = PackageCacheScanner.unreferenced(in: fx.url("Library/pnpm/store"))
        #expect(measure.files == 1)
        #expect(measure.bytes >= 32_000 && measure.bytes < 64_000)

        let found = await rows(fx, fx.context())
        let pnpm = try #require(found.first { $0.id == "packages.pnpm" })
        #expect(pnpm.totalBytes == measure.bytes)
    }

    @Test func excludedCachesAreLeftOut() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".npm/_cacache/a", bytes: 20_000)
        try fx.file("Library/Caches/ms-playwright/chromium/chrome", bytes: 20_000)
        let found = await rows(fx, fx.context { $0.exclusions = ["~/.npm"] })
        #expect(found.map(\.id) == ["packages.playwright"])
    }

    @Test func aCommandThatWouldReachAnExcludedFolderIsNotOffered() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".cache/uv/wheels-v5/a.whl", bytes: 20_000)
        try fx.file(".cache/uv/archive-v0/b", bytes: 20_000)
        try fx.tool("uv", "if [ \"$1 $2\" = 'cache dir' ]; then echo '\(fx.url(".cache/uv").path)'; fi")
        #expect(await rows(fx, fx.context()).map(\.id) == ["packages.uv"])
        #expect(await rows(fx, fx.context { $0.exclusions = ["~/.cache/uv/wheels-v5"] }).isEmpty)
    }

    @Test func aToolThatCannotNameItsCacheLeavesItToTheFolder() async throws {
        let fx = try DeveloperFixture()
        try fx.file("Library/Caches/Yarn/v6/a.tgz", bytes: 20_000)
        try fx.tool("yarn", "echo 'Usage Error: No project found' >&2\nexit 1")
        let row = try #require(await rows(fx, fx.context()).first)
        #expect(row.id == "packages.yarn")
        #expect(row.detail == "~/Library/Caches/Yarn")
        #expect(row.parts.first?.method == .deleteContents)
    }

    @Test func aPnpmStoreProjectsLinkIntoIsLeftToPnpm() async throws {
        let fx = try DeveloperFixture()
        try fx.file("Library/pnpm/store/v11/files/bb/unused", bytes: 32_000)
        try fx.file("Library/pnpm/store/v11/links/left-pad/index.js", bytes: 4_000)
        #expect(await rows(fx, fx.context()).isEmpty)

        try fx.tool("pnpm", "if [ \"$*\" = 'store path' ]; then echo '\(fx.url("Library/pnpm/store/v11").path)'; fi")
        let row = try #require(await rows(fx, fx.context()).first)
        #expect(row.detail == "pnpm store prune")
        #expect(row.parts.first?.method == .command(tool: "pnpm", arguments: ["store", "prune"]))
    }

    @Test func cachesGoToTheTrashWhenTheUserAskedForThat() async throws {
        let fx = try DeveloperFixture()
        try fx.file("Library/Caches/ms-playwright/chromium-1140/chrome", bytes: 20_000)
        try fx.file("Library/Caches/ms-playwright/firefox-1465/firefox", bytes: 20_000)
        // The engine follows the setting; the stand-in home has its own Trash.
        let context = fx.context { $0.cacheRemoval = .trash }
        let report = await DeveloperScanner(context: context).scan()
        #expect(report.row("packages.playwright")?.parts.first?.method == .deleteContents)
        _ = await DeveloperCleaner(context: context).clean(report, selection: report.defaultSelection())
        #expect(fx.children("Library/Caches/ms-playwright").isEmpty)
        #expect(fx.children(".Trash") == ["chromium-1140", "firefox-1465"])
    }

    @Test func homebrewsDryRunIsReadInItsOwnUnits() throws {
        let text = """
        Would remove: /opt/homebrew/Cellar/glib/2.80 (501 files, 40.1MB)
        Would remove: /Users/you/Library/Caches/Homebrew/pcre2--10.44.tar.gz (8.7MB)
        ==> This operation would free approximately 230.3MB of disk space.
        """
        let estimate = try #require(PackageCacheScanner.parseHomebrewDryRun(text))
        #expect(estimate.bytes == Int64((230.3 * 1024 * 1024).rounded()))
        #expect(estimate.items == 2)
        // Nothing to remove prints nothing.
        #expect(PackageCacheScanner.parseHomebrewDryRun("")?.bytes == 0)
        // Lines Sauber does not understand are no estimate at all.
        #expect(PackageCacheScanner.parseHomebrewDryRun("Would remove: /x (1 file)\n") == nil)
    }

    @Test func homebrewIsLeftOutWhenItsDryRunFails() async throws {
        let fx = try DeveloperFixture()
        try fx.file("Library/Caches/Homebrew/downloads/a.tar.gz", bytes: 20_000)
        try fx.tool("brew", "if [ \"$1\" = '--cache' ]; then echo '\(fx.url("Library/Caches/Homebrew").path)'; exit 0; fi\nexit 1")
        let found = await rows(fx, fx.context())
        #expect(found.isEmpty)
    }

    @Test func aToolThatNamesAFolderThatIsNoCacheIsNotBelieved() async throws {
        let fx = try DeveloperFixture()
        try fx.file("Documents/thesis.tex", bytes: 20_000)
        // `uv cache clean` removes the whole folder it names.
        for place in [fx.home.path, fx.root.path, fx.url("Documents").path, fx.url("Library").path] {
            try fx.folder("Library")
            try fx.tool("uv", "if [ \"$1 $2\" = 'cache dir' ]; then echo '\(place)'; fi")
            #expect(await rows(fx, fx.context()).isEmpty, "\(place)")
        }
    }

    @Test func homebrewIsNotSelectedWhenItWouldUninstallSomething() async throws {
        let fx = try DeveloperFixture()
        try fx.file("Library/Caches/Homebrew/downloads/a.tar.gz", bytes: 20_000)
        func brew(_ extra: String) throws {
            try fx.tool("brew", """
            if [ "$1" = '--cache' ]; then echo '\(fx.url("Library/Caches/Homebrew").path)'; exit 0; fi
            echo 'Would remove: /opt/homebrew/Cellar/glib/2.80 (501 files, 40.1MB)'
            \(extra)
            echo '==> This operation would free approximately 40.1MB of disk space.'
            """)
        }
        try brew(":")
        let plain = try #require(await rows(fx, fx.context()).first)
        #expect(plain.defaultSelection(scope: .staleOnly) == .all)
        try brew("echo '==> Would autoremove 1 unneeded formula:'; echo 'pcre2'")
        let removes = try #require(await rows(fx, fx.context()).first)
        #expect(removes.defaultSelection(scope: .everything) == DeveloperSelection.nothing)
        #expect(removes.whatHappens.contains("uninstalls"))
    }
}
