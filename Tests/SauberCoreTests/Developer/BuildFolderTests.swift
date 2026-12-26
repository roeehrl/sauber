import Foundation
import Testing
@testable import SauberCore

@Suite struct BuildFolderTests {
    /// The build folders found below the fixture's home, as paths relative to it.
    private func find(_ fx: DeveloperFixture, exclusions: [String] = [], roots: [String]? = nil) -> [String: BuildFolder] {
        let finder = BuildFolderFinder(env: fx.context().env, exclusions: exclusions.map { fx.url($0) })
        let result = finder.find(in: roots?.map { fx.url($0) } ?? [fx.home])
        let prefix = fx.home.path + "/"
        return Dictionary(uniqueKeysWithValues: result.folders.map { (String($0.url.path.dropFirst(prefix.count)), $0) })
    }

    @Test func markerFilesDecideWhatIsABuildFolder() throws {
        let fx = try DeveloperFixture()
        try fx.file("git/rusty/Cargo.toml")
        try fx.file("git/rusty/target/CACHEDIR.TAG")
        try fx.file("git/rusty/target/debug/app", bytes: 20_000)
        try fx.file("git/web/package.json")
        try fx.file("git/web/node_modules/left-pad/index.js")
        try fx.file("git/web/.next/cache/a")
        try fx.file("git/py/pyproject.toml")
        try fx.file("git/py/.venv/pyvenv.cfg")
        try fx.file("git/py2/requirements.txt")
        try fx.file("git/py2/venv/pyvenv.cfg")
        try fx.file("git/android/build.gradle.kts")
        try fx.file("git/android/build/outputs/apk/app.apk")
        try fx.file("git/android/.gradle/9.0/checksums.bin")
        try fx.file("git/swifty/Package.swift")
        try fx.file("git/swifty/.build/debug/app")
        try fx.file("git/ios/App.xcodeproj/project.pbxproj")
        try fx.file("git/ios/build/Debug-iphoneos/App.app/App")
        try fx.file("git/cpp/CMakeLists.txt")
        try fx.file("git/cpp/build/CMakeCache.txt")
        try fx.file("git/java/pom.xml")
        try fx.file("git/java/target/classes/A.class")

        let found = find(fx)
        #expect(found["git/rusty/target"]?.kind == .target)
        #expect(found["git/rusty/target"]?.language == "Rust")
        #expect(found["git/web/node_modules"]?.kind == .nodeModules)
        #expect(found["git/web/.next"]?.kind == .output)
        #expect(found["git/py/.venv"]?.kind == .venv)
        #expect(found["git/py2/venv"]?.kind == .venv)
        #expect(found["git/android/build"]?.language == "Gradle")
        #expect(found["git/android/.gradle"]?.kind == .output)
        #expect(found["git/swifty/.build"]?.language == "Swift")
        #expect(found["git/ios/build"]?.language == "Xcode")
        #expect(found["git/cpp/build"]?.language == "CMake")
        #expect(found["git/java/target"]?.language == "Maven")
        #expect(found.count == 11)
    }

    @Test func aFolderWithoutProofIsLeftAlone() throws {
        let fx = try DeveloperFixture()
        // "build" and "dist" beside package.json may be source: nothing says a tool made them.
        try fx.file("git/site/package.json")
        try fx.file("git/site/build/webpack.config.js")
        try fx.file("git/site/dist/index.js")
        // The same names, listed in .gitignore: build output.
        try fx.file("git/app/package.json")
        try fx.file("git/app/.gitignore", text: "node_modules\n/dist\nbuild/\n")
        try fx.file("git/app/build/index.js")
        try fx.file("git/app/dist/index.js")
        // "target" beside Cargo.toml that cargo did not write.
        try fx.file("git/crate/Cargo.toml")
        try fx.file("git/crate/target/notes.txt")
        // A folder called venv that is not a virtual environment.
        try fx.file("git/tool/requirements.txt")
        try fx.file("git/tool/venv/README.md")
        // A CMake project whose "build" holds scripts.
        try fx.file("git/lib/CMakeLists.txt")
        try fx.file("git/lib/build/make-release.sh")
        // node_modules with no package.json beside it.
        try fx.file("git/stray/node_modules/x/index.js")
        // A build folder with no marker file beside it at all.
        try fx.file("git/plain/target/debug/app")

        let found = find(fx)
        #expect(Set(found.keys) == ["git/app/build", "git/app/dist"])
    }

    @Test func gitignoreLinesAreReadCarefully() {
        func verdict(_ text: String, _ folder: String) -> Bool? {
            GitIgnore(base: "/p", text: text).verdict(forFolder: "/p/" + folder)
        }
        #expect(verdict("dist\n", "dist") == true)
        #expect(verdict("dist/\n", "dist") == true)
        #expect(verdict("/dist\n", "dist") == true)
        #expect(verdict("/dist/*\n", "dist") == true)
        #expect(verdict("**/dist\n", "packages/a/dist") == true)
        #expect(verdict("dist\n", "packages/a/dist") == true)
        #expect(verdict("packages/a/dist\n", "packages/a/dist") == true)
        #expect(verdict("*.log\n# dist\n", "dist") == nil)
        #expect(verdict("distribution\n", "dist") == nil)
        // Anchored to the top: a deeper folder of the same name is not meant.
        #expect(verdict("/dist\n", "packages/a/dist") == nil)
        // Brought back, or something inside it kept: not build output for certain.
        #expect(verdict("dist\n!dist\n", "dist") == false)
        #expect(verdict("dist/*\n!dist/keep.js\n", "dist") == false)
        // The last line that matches wins, as in git.
        #expect(verdict("!dist\ndist\n", "dist") == true)
    }

    @Test func aDeeperGitignoreOverrulesTheOneAbove() throws {
        let fx = try DeveloperFixture()
        try fx.file("git/mono/.gitignore", text: "dist\n")
        try fx.file("git/mono/packages/a/package.json")
        try fx.file("git/mono/packages/a/dist/index.js")
        try fx.file("git/mono/packages/b/package.json")
        try fx.file("git/mono/packages/b/.gitignore", text: "!dist\n")
        try fx.file("git/mono/packages/b/dist/index.js")
        let found = find(fx)
        #expect(Set(found.keys) == ["git/mono/packages/a/dist"])
    }

    @Test func buildFoldersAreNeverEntered() throws {
        let fx = try DeveloperFixture()
        try fx.file("git/web/package.json")
        try fx.file("git/web/node_modules/dep/package.json")
        try fx.file("git/web/node_modules/dep/node_modules/deeper/index.js")
        try fx.file("git/rusty/Cargo.toml")
        try fx.file("git/rusty/target/CACHEDIR.TAG")
        try fx.file("git/rusty/target/package/inner/Cargo.toml")
        try fx.file("git/rusty/target/package/inner/target/CACHEDIR.TAG")
        // An unproven "build" is not entered either: what is in it is not a project.
        try fx.file("git/site/package.json")
        try fx.file("git/site/build/package.json")
        try fx.file("git/site/build/node_modules/x/index.js")
        let found = find(fx)
        #expect(Set(found.keys) == ["git/web/node_modules", "git/rusty/target"])
    }

    @Test func librariesHiddenFoldersAndAppsAreSkipped() throws {
        let fx = try DeveloperFixture()
        for place in ["Library/Thing", ".config/thing", ".Trash/old", "Applications/Tool.app/Contents", "Pictures/shoot"] {
            try fx.file("\(place)/package.json")
            try fx.file("\(place)/node_modules/x/index.js")
        }
        try fx.file("git/Thing.app/Contents/Resources/package.json")
        try fx.file("git/Thing.app/Contents/Resources/node_modules/x/index.js")
        try fx.file("git/repo/.git/modules/package.json")
        try fx.file("git/repo/.git/modules/node_modules/x/index.js")
        // A hidden folder further down may well hold projects: worktrees do.
        try fx.file("git/repo/.worktrees/feature/package.json")
        try fx.file("git/repo/.worktrees/feature/node_modules/x/index.js")
        let found = find(fx)
        #expect(Set(found.keys) == ["git/repo/.worktrees/feature/node_modules"])
    }

    @Test func aStrayPackageFileInHomeDoesNotMakeHomeAProject() throws {
        let fx = try DeveloperFixture()
        try fx.file("package.json")
        try fx.file("node_modules/x/index.js")
        try fx.file("git/web/package.json")
        try fx.file("git/web/node_modules/x/index.js")
        try fx.age("git/web", days: 90)
        let found = find(fx)
        #expect(Set(found.keys) == ["git/web/node_modules"])
        // The old project is still seen as old, although the home folder changed today.
        let modified = try #require(found["git/web/node_modules"]?.projectModified)
        #expect(modified < Date().addingTimeInterval(-80 * 86_400))
    }

    @Test func excludedFoldersAreNotLookedAt() throws {
        let fx = try DeveloperFixture()
        try fx.file("git/a/package.json")
        try fx.file("git/a/node_modules/x/index.js")
        try fx.file("work/b/package.json")
        try fx.file("work/b/node_modules/x/index.js")
        try fx.file("work/c/package.json")
        try fx.file("work/c/node_modules/x/index.js")
        #expect(Set(find(fx, exclusions: ["work"]).keys) == ["git/a/node_modules"])
        #expect(Set(find(fx, exclusions: ["work/b/node_modules"]).keys) == ["git/a/node_modules", "work/c/node_modules"])
        // Something excluded inside a build folder keeps all of it.
        #expect(Set(find(fx, exclusions: ["work/b/node_modules/x"]).keys) == ["git/a/node_modules", "work/c/node_modules"])
        #expect(Set(find(fx, roots: ["work"]).keys) == ["work/b/node_modules", "work/c/node_modules"])
    }

    @Test func aProjectIsStaleWhenNothingInItChangedForTheSetDays() async throws {
        let fx = try DeveloperFixture()
        // Untouched for 90 days.
        try fx.file("git/old/Cargo.toml")
        try fx.file("git/old/src/main.rs")
        try fx.file("git/old/target/CACHEDIR.TAG")
        try fx.file("git/old/target/debug/app", bytes: 60_000)
        try fx.age("git/old", days: 90)
        // Build output is old, but a source file changed today.
        try fx.file("git/active/Cargo.toml")
        try fx.file("git/active/target/CACHEDIR.TAG")
        try fx.file("git/active/target/debug/app", bytes: 30_000)
        try fx.age("git/active", days: 90)
        try fx.file("git/active/src/main.rs")
        // Sources are old, but it was built today.
        try fx.file("git/built/Cargo.toml")
        try fx.file("git/built/src/main.rs")
        try fx.age("git/built", days: 90)
        try fx.file("git/built/target/CACHEDIR.TAG")
        // A package nobody touched, inside a repository that is in use.
        try fx.file("git/mono/.git/HEAD")
        try fx.file("git/mono/packages/quiet/package.json")
        try fx.file("git/mono/packages/quiet/node_modules/x/index.js", bytes: 20_000)
        try fx.age("git/mono", days: 90)
        try fx.file("git/mono/packages/busy/index.js")

        let context = fx.context()
        let (rows, notes) = await BuildFolderScanner(context: context).scan(progress: { _ in })
        #expect(notes.isEmpty)
        let target = try #require(rows.first { $0.id == "build.target" })
        #expect(target.title == "target")
        #expect(target.detail == "Rust · 3 projects")
        #expect(target.layout == .bar && target.showsTotal)
        let stale = target.parts.filter(\.stale).flatMap(\.paths).map { context.env.display($0) }
        #expect(stale == ["~/git/old/target"])
        #expect(target.staleBytes >= 60_000 && target.staleBytes < target.totalBytes)
        #expect(target.defaultSelection(scope: .staleOnly) == .stale)
        #expect(target.defaultSelection(scope: .everything) == .all)
        #expect(target.parts.allSatisfy { $0.method == .delete })

        let modules = try #require(rows.first { $0.id == "build.nodeModules" })
        #expect(modules.detail == "Node · 1 folder")
        #expect(modules.staleBytes == 0)
        #expect(modules.defaultSelection(scope: .staleOnly) == DeveloperSelection.nothing)
    }

    @Test func theStaleDaysComeFromSettings() async throws {
        let fx = try DeveloperFixture()
        try fx.file("git/app/package.json")
        try fx.file("git/app/node_modules/x/index.js", bytes: 20_000)
        try fx.age("git/app", days: 10)
        let month = await BuildFolderScanner(context: fx.context()).scan(progress: { _ in }).rows
        #expect(month.first?.staleBytes == 0)
        let week = await BuildFolderScanner(context: fx.context { $0.staleBuildFolderDays = 7 }).scan(progress: { _ in }).rows
        #expect(week.first?.staleBytes == week.first?.totalBytes)
        #expect((week.first?.totalBytes ?? 0) >= 20_000)
    }

    @Test func rowsAreNamedAfterWhatWasFound() {
        func folder(_ path: String, _ kind: BuildFolderKind, _ language: String) -> BuildFolder {
            BuildFolder(url: URL(fileURLWithPath: "/p/" + path), kind: kind, language: language, projectModified: nil)
        }
        let output = [
            folder("a/build", .output, "Gradle"), folder("b/build", .output, "CMake"), folder("c/dist", .output, "Node"),
        ]
        #expect(BuildFolderScanner.title(.output, output) == "build, dist")
        #expect(BuildFolderScanner.detail(.output, output) == "Mixed · 3 folders")
        #expect(BuildFolderScanner.detail(.venv, [folder("a/.venv", .venv, "Python")]) == "Python · 1 environment")
        let targets = [folder("a/target", .target, "Maven"), folder("b/target", .target, "Rust")]
        #expect(BuildFolderScanner.detail(.target, targets) == "Rust and Maven · 2 projects")
        #expect(BuildFolderScanner.title(.nodeModules, []) == "node_modules")
    }

    @Test func projectFoldersFromSettingsReplaceTheHomeFolder() throws {
        let fx = try DeveloperFixture()
        try fx.folder("git/inner")
        try fx.folder("work")
        let all = BuildFolderScanner(context: fx.context()).roots().map(\.path)
        #expect(all == [fx.home.path])
        let set = BuildFolderScanner(context: fx.context { $0.projectFolders = ["~/git", "~/git/inner", "~/work", "~/missing"] })
            .roots().map(\.path)
        #expect(set == [fx.url("git").path, fx.url("work").path])
    }

    @Test func chosenFoldersThatCannotBeSearchedAreSaidAndNotReplaced() async throws {
        let fx = try DeveloperFixture()
        try fx.file("git/web/package.json")
        try fx.file("git/web/node_modules/x/index.js")
        try fx.systemFolder("/Volumes/Work")
        let scanner = BuildFolderScanner(context: fx.context { $0.projectFolders = ["~/missing", "/Volumes/Work"] })
        // The home folder is not searched instead: the user chose other folders.
        #expect(scanner.roots().isEmpty)
        let found = await scanner.scan(progress: { _ in })
        #expect(found.rows.isEmpty)
        #expect(found.notes == [
            "~/missing was not found, so build folders in it are not listed.",
            "/Volumes/Work is outside your home folder, so build folders in it are not listed.",
        ])
    }

    @Test func aProjectWithAnUnreadableFolderCountsAsInUse() throws {
        let fx = try DeveloperFixture()
        try fx.file("git/app/package.json")
        try fx.file("git/app/node_modules/x/index.js")
        try fx.file("git/app/src/private/a.js")
        try fx.age("git/app", days: 90)
        let closed = fx.url("git/app/src/private").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed) }
        let modified = try #require(find(fx)["git/app/node_modules"]?.projectModified)
        #expect(modified > Date().addingTimeInterval(-86_400))
    }

    @Test func aFolderKeptUnderVersionControlIsNotBuildOutput() throws {
        let fx = try DeveloperFixture()
        // Looks like Gradle's output, but .gitignore brings it back.
        try fx.file("git/lib/build.gradle")
        try fx.file("git/lib/.gitignore", text: "build/*\n!build/libs\n")
        try fx.file("git/lib/build/libs/shipped.jar")
        // Finished releases somebody keeps beside an Xcode project.
        try fx.file("git/mac/App.xcodeproj/project.pbxproj")
        try fx.file("git/mac/build/Release 1.0/App.dmg")
        // What xcodebuild itself leaves.
        try fx.file("git/ios/App.xcodeproj/project.pbxproj")
        try fx.file("git/ios/build/XCBuildData/build.db")
        #expect(Set(find(fx).keys) == ["git/ios/build"])
    }

    @Test func aBuildFolderWithARepositoryInItIsNotOffered() async throws {
        let fx = try DeveloperFixture()
        // `pip install -e git+…` clones into the environment, where people then edit it.
        try fx.file("git/py/pyproject.toml")
        try fx.file("git/py/.venv/pyvenv.cfg")
        try fx.file("git/py/.venv/src/foo/.git/HEAD")
        try fx.file("git/py/.venv/src/foo/foo.py")
        // A worktree in an ignored folder has a file called ".git".
        try fx.file("git/web/package.json")
        try fx.file("git/web/.gitignore", text: "dist\n")
        try fx.file("git/web/dist/.git", text: "gitdir: ../.git/worktrees/pages\n")
        try fx.file("git/web/node_modules/x/index.js", bytes: 20_000)
        // Sources the tools downloaded themselves do not count.
        try fx.file("git/swifty/Package.swift")
        try fx.file("git/swifty/.build/checkouts/dep/.git/HEAD")
        try fx.file("git/swifty/.build/debug/app", bytes: 20_000)
        try fx.file("git/cpp/CMakeLists.txt")
        try fx.file("git/cpp/build/CMakeCache.txt")
        try fx.file("git/cpp/build/_deps/dep-src/.git/HEAD")
        for name in ["py", "web", "swifty", "cpp"] { try fx.age("git/\(name)", days: 90) }

        let context = fx.context { $0.developerScope = .everything }
        let found = await BuildFolderScanner(context: context).scan(progress: { _ in })
        let paths = found.rows.flatMap(\.parts).flatMap(\.paths).map { context.env.display($0) }
        #expect(Set(paths) == ["~/git/web/node_modules", "~/git/swifty/.build", "~/git/cpp/build"])
        #expect(found.notes.count == 1)
        #expect(found.notes.first?.hasPrefix("2 build folders have a source code repository in them") == true)

        // The same name in the wrong place proves nothing.
        #expect(!BuildFolderFinder.holdsRepository(fx.url("git/swifty/.build")))
        try fx.file("git/swifty/.build/mine/.git/HEAD")
        #expect(BuildFolderFinder.holdsRepository(fx.url("git/swifty/.build")))
        #expect(BuildFolderScanner.repositoryNote(["~/a/.venv"]) == "~/a/.venv has a source code repository in it, so it is not listed.")
    }

    @Test func aProjectSomethingRunsFromIsNotStale() async throws {
        let fx = try DeveloperFixture()
        for name in ["idle", "served", "scheduled"] {
            try fx.file("git/\(name)/pyproject.toml")
            try fx.file("git/\(name)/.venv/pyvenv.cfg")
            try fx.file("git/\(name)/.venv/bin/python", bytes: 20_000)
            try fx.age("git/\(name)", days: 90)
        }
        // One runs right now, one is started by a background job at night.
        let job: [String: Any] = [
            "Label": "nightly", "ProgramArguments": [fx.url("git/scheduled/.venv/bin/python").path, "-m", "job"],
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
        try plist.write(to: try fx.folder("Library/LaunchAgents").appendingPathComponent("nightly.plist"))
        let context = fx.context()

        func stale(_ running: [String]?) async -> [String] {
            await BuildFolderScanner(context: context, running: running).scan(progress: { _ in }).rows
                .flatMap(\.parts).filter(\.stale).flatMap(\.paths).map { context.env.display($0) }.sorted()
        }
        #expect(await stale([fx.url("git/served").path + "/"]) == ["~/git/idle/.venv"])
        #expect(await stale([]) == ["~/git/idle/.venv", "~/git/served/.venv"])
        // Not knowing what runs is the same as it running.
        #expect(await stale(nil).isEmpty)
    }
}
