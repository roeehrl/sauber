import Darwin
import Foundation
import Testing
@testable import SauberCore

@Suite struct DiskMapClassifierTests {
    private func classifier(_ fixture: DiskMapFixture, _ change: (inout SauberSettings) -> Void = { _ in }) -> DiskMapClassifier {
        let context = fixture.context(change)
        return DiskMapClassifier(env: context.env, settings: context.settings.value)
    }

    // MARK: - The table

    @Test func everyPatternHasAnIdAndAReason() {
        let ids = DiskMapPattern.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for pattern in DiskMapPattern.all {
            #expect(!pattern.reason.isEmpty)
            // What is clearable names the section that clears it; an exception has none.
            #expect((pattern.state == .keep) == (pattern.section == nil), "\(pattern.id)")
        }
    }

    @Test func onlyBuildFoldersHaveASecondReason() {
        for pattern in DiskMapPattern.all {
            #expect((pattern.test == .projectUntouched) == (pattern.freshReason != nil))
        }
    }

    @Test func reasonsAreFilledInFromSettings() throws {
        let fixture = try DiskMapFixture()
        let c = classifier(fixture) { $0.staleBuildFolderDays = 45 }
        for pattern in c.patterns {
            #expect(!pattern.reason.contains("{"))
            #expect(pattern.freshReason?.contains("{") != true)
        }
        #expect(c.patterns.first { $0.id == "build-target" }?.reason.contains("45 days") == true)
    }

    // MARK: - What rebuilds itself is safe

    @Test func cachesAndLogsAreSafeAndBelongToSystemJunk() throws {
        let fixture = try DiskMapFixture()
        try fixture.file("Library/Caches/com.example.app/data.bin")
        try fixture.file("Library/Logs/Example/run.log")
        let safari = "Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"
        try fixture.file(safari + "/blob")
        let c = classifier(fixture)
        for path in ["Library/Caches", "Library/Logs", safari] {
            let verdict = c.verdict(for: fixture.url(path))
            #expect(verdict?.state == .safe)
            #expect(verdict?.section == .systemJunk)
        }
        // What is inside inherits it.
        #expect(c.verdict(for: fixture.url("Library/Caches/com.example.app/data.bin"))?.state == .safe)
    }

    /// System Junk leaves these alone, so the map may not call them safe.
    @Test func cachesSystemJunkLeavesAloneAreKept() throws {
        let fixture = try DiskMapFixture()
        let kept = [
            "JetBrains/IntelliJIdea2026.1/LocalHistory", "com.apple.bird", "CloudKit", "pypoetry/virtualenvs",
            "Google/AndroidStudio2026.1/LocalHistory", ".hidden", "io.github.roeehrl.sauber",
        ]
        for path in kept + ["com.apple.Safari", "Google/Chrome"] { try fixture.file("Library/Caches/\(path)/file") }
        try fixture.file("Library/Containers/com.example.app/Data/Library/Caches/blob")
        let c = classifier(fixture)
        for path in kept {
            #expect(c.verdict(for: fixture.url("Library/Caches/\(path)"))?.state == .keep, "\(path)")
            #expect(c.verdict(for: fixture.url("Library/Caches/\(path)/file"))?.state == .keep, "\(path)")
        }
        #expect(c.verdict(for: fixture.url("Library/Caches/com.apple.Safari"))?.state == .safe)
        #expect(c.verdict(for: fixture.url("Library/Caches/Google/Chrome"))?.state == .safe)
        #expect(c.verdict(for: fixture.url("Library/Containers/com.example.app/Data/Library/Caches")) == nil)
    }

    @Test func signedInBrowserProfilesInACacheFolderAreKept() throws {
        let fixture = try DiskMapFixture()
        let profiles = [
            "ms-playwright-mcp/mcp-chrome-7ab21c", "ms-playwright/daemon/4f1c/ud-default-chromium", "some-robot/profiles/work",
        ]
        for path in profiles { try fixture.file("Library/Caches/\(path)/Default/Cookies") }
        try fixture.file("Library/Caches/checkout/project/.git/HEAD")
        try fixture.file("Library/Caches/ms-playwright/chromium-1260/program")
        try fixture.file("Library/Caches/plain/cookies/blob")
        try fixture.file("Library/Caches/rclone/vfs/drive/draft.txt")
        let c = classifier(fixture)
        for path in profiles + ["ms-playwright", "checkout/project", "rclone/vfs"] {
            #expect(c.verdict(for: fixture.url("Library/Caches/\(path)"))?.state == .keep, "\(path)")
        }
        for path in ["ms-playwright/chromium-1260", "plain", "plain/cookies"] {
            #expect(c.verdict(for: fixture.url("Library/Caches/\(path)"))?.state == .safe, "\(path)")
        }
    }

    @Test func aBuildFolderWithARepositoryInItIsKept() throws {
        let fixture = try DiskMapFixture()
        try fixture.text("Projects/py/requirements.txt", "requests")
        try fixture.text("Projects/py/.venv/pyvenv.cfg", "home = /usr/bin")
        try fixture.file("Projects/py/.venv/src/foo/.git/HEAD")
        fixture.age("Projects", days: 120)
        #expect(classifier(fixture).verdict(for: fixture.url("Projects/py/.venv"))?.state == .keep)
        #expect(classifier(fixture) { $0.developerScope = .everything }.verdict(for: fixture.url("Projects/py/.venv"))?.state == .keep)
    }

    @Test func pnpmKeepsWhatProjectsLinkTo() throws {
        let fixture = try DiskMapFixture()
        let used = try fixture.file("Library/pnpm/store/v10/files/aa/used")
        try fixture.file("Library/pnpm/store/v10/files/aa/unused")
        try fixture.folder("Projects/web")
        try FileManager.default.linkItem(at: used, to: fixture.url("Projects/web/used"))
        let c = classifier(fixture)
        #expect(c.verdict(for: used) == nil)
        #expect(c.verdict(for: fixture.url("Library/pnpm/store/v10/files/aa/unused"))?.state == .safe)
    }

    @Test func signInsBesideModelsAreKept() throws {
        let fixture = try DiskMapFixture()
        try fixture.file(".cache/huggingface/hub/model/blob")
        try fixture.file(".cache/huggingface/token")
        try fixture.file(".ollama/id_ed25519")
        try fixture.file(".ollama/models/blobs/a")
        let c = classifier(fixture)
        #expect(c.verdict(for: fixture.url(".cache/huggingface/hub"))?.state == .review)
        #expect(c.verdict(for: fixture.url(".ollama/models"))?.state == .review)
        #expect(c.verdict(for: fixture.url(".cache/huggingface/token")) == nil)
        #expect(c.verdict(for: fixture.url(".ollama/id_ed25519")) == nil)
    }

    @Test func packageCachesAreSafeAndBelongToDeveloper() throws {
        let fixture = try DiskMapFixture()
        let paths = [
            ".gradle/caches", ".cache/uv", "Library/Caches/go-build", "Library/Caches/CocoaPods", "Library/pnpm/store",
            "Library/Caches/ms-playwright/chromium-1260", ".npm/_cacache", ".cargo/registry/cache", "Library/Developer/Xcode/DerivedData",
        ]
        for path in paths { try fixture.file(path + "/inside/file") }
        let c = classifier(fixture)
        for path in paths {
            let verdict = c.verdict(for: fixture.url(path))
            #expect(verdict?.state == .safe, "\(path)")
            #expect(verdict?.section == .developer, "\(path)")
        }
    }

    @Test func everythingElseIsKept() throws {
        let fixture = try DiskMapFixture()
        let paths = [
            "Documents/letter.txt", "Library/Application Support/App/store.db", "Library/Mail/V10/mbox",
            "Library/Containers/com.example.app/Data/Documents/file", ".gradle/gradle.properties", ".ssh/id_ed25519",
            "Pictures/Photos Library.photoslibrary/database/Photos.sqlite", ".Trash/old.txt", ".m2/repository/a.jar",
        ]
        for path in paths { try fixture.file(path) }
        let c = classifier(fixture)
        for path in paths {
            #expect(c.verdict(for: fixture.url(path)) == nil, "\(path)")
        }
        #expect(c.verdict(for: fixture.url("Library")) == nil)
        #expect(c.verdict(for: fixture.home) == nil)
    }

    @Test func nothingOutsideHomeIsClassified() throws {
        let fixture = try DiskMapFixture()
        let outside = fixture.root.appendingPathComponent("Library/Caches/thing")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let c = classifier(fixture)
        #expect(c.verdict(for: outside) == nil)
        #expect(c.verdict(for: outside.deletingLastPathComponent()) == nil)
    }

    // MARK: - Build folders, by how long the project has been left alone

    @Test func aBuildFolderInAnUntouchedProjectIsSafe() throws {
        let fixture = try DiskMapFixture()
        try fixture.text("Projects/old/Cargo.toml", "[package]")
        try fixture.file("Projects/old/src/main.rs")
        try fixture.file("Projects/old/target/debug/app")
        fixture.age("Projects/old", days: 90)
        let verdict = classifier(fixture).verdict(for: fixture.url("Projects/old/target"))
        #expect(verdict?.state == .safe)
        #expect(verdict?.section == .developer)
        #expect(verdict?.pattern == "build-target")
    }

    @Test func aBuildFolderInAProjectInUseIsOnlyWorthALook() throws {
        let fixture = try DiskMapFixture()
        try fixture.text("Projects/new/Cargo.toml", "[package]")
        try fixture.file("Projects/new/target/debug/app")
        fixture.age("Projects/new", days: 90)
        // One source file changed today.
        try fixture.file("Projects/new/src/main.rs")
        let verdict = classifier(fixture).verdict(for: fixture.url("Projects/new/target"))
        #expect(verdict?.state == .review)
        #expect(verdict?.section == .developer)
    }

    @Test func aRecentBuildKeepsAnOldProjectFresh() throws {
        let fixture = try DiskMapFixture()
        try fixture.text("Projects/built/package.json", "{}")
        try fixture.file("Projects/built/index.js")
        fixture.age("Projects/built", days: 200)
        // Installed again today, without a change to the project itself.
        try fixture.file("Projects/built/node_modules/left-pad/index.js")
        let c = classifier(fixture)
        #expect(c.verdict(for: fixture.url("Projects/built/node_modules"))?.state == .review)
    }

    @Test func aFolderThatIsOnlyCalledBuildIsKept() throws {
        let fixture = try DiskMapFixture()
        try fixture.file("Projects/notes/build/plan.txt")
        try fixture.file("Projects/notes/target/list.txt")
        try fixture.file("Projects/notes/venv/readme.txt")
        fixture.age("Projects/notes", days: 400)
        let c = classifier(fixture)
        #expect(c.verdict(for: fixture.url("Projects/notes/build")) == nil)
        #expect(c.verdict(for: fixture.url("Projects/notes/target")) == nil)
        #expect(c.verdict(for: fixture.url("Projects/notes/venv")) == nil)
    }

    /// A project file beside a folder is not proof: "build" and "dist" can be source.
    @Test func aBuildFolderNeedsProofThatAToolMadeIt() throws {
        let fixture = try DiskMapFixture()
        try fixture.text("Projects/web/package.json", "{}")
        try fixture.file("Projects/web/build/webpack.config.js")
        try fixture.file("Projects/web/dist/bundle.js")
        try fixture.text("Projects/web/.gitignore", "dist/\n")
        try fixture.text("Projects/rust/Cargo.toml", "")
        try fixture.file("Projects/rust/target/notes.txt")
        try fixture.text("Projects/cmake/CMakeLists.txt", "")
        try fixture.file("Projects/cmake/build/scripts/release.sh")
        // An environment nobody wrote the requirements of cannot be made again.
        try fixture.text("Projects/py/.venv/pyvenv.cfg", "home = /usr/bin")
        fixture.age("Projects", days: 200)
        let c = classifier(fixture)
        for path in ["web/build", "rust/target", "cmake/build", "py/.venv"] {
            #expect(c.verdict(for: fixture.url("Projects/" + path)) == nil, "\(path)")
        }
        #expect(c.verdict(for: fixture.url("Projects/web/dist"))?.state == .safe)
    }

    @Test func ignoreFilesAreReadCautiously() {
        func lists(_ text: String, _ folder: String) -> Bool? {
            DiskMapIgnoreFile(base: "/p", text: text).lists(folder: "/p/" + folder)
        }
        #expect(lists("dist/", "dist") == true)
        #expect(lists("/dist", "dist") == true)
        #expect(lists("/dist", "web/dist") == nil)
        #expect(lists("**/dist/**", "web/dist") == true)
        #expect(lists("# dist\n", "dist") == nil)
        #expect(lists("dist\n!dist", "dist") == false)
        // Something in it is under version control.
        #expect(lists("dist/*\n!dist/keep.js", "dist") == false)
        #expect(DiskMapIgnoreFile(base: "/p", text: "dist").lists(folder: "/elsewhere/dist") == nil)
    }

    /// A package nobody touched, in a repository somebody works on.
    @Test func aPackageIsInUseWhileItsRepositoryIs() throws {
        let fixture = try DiskMapFixture()
        try fixture.folder("Projects/mono/.git")
        try fixture.text("Projects/mono/packages/a/package.json", "{}")
        try fixture.file("Projects/mono/packages/a/node_modules/dep/index.js")
        try fixture.file("Projects/mono/packages/b/index.js")
        fixture.age("Projects/mono", days: 200)
        let modules = fixture.url("Projects/mono/packages/a/node_modules")
        #expect(classifier(fixture).verdict(for: modules)?.state == .safe)
        try fixture.file("Projects/mono/packages/b/index.js", bytes: 100)
        #expect(classifier(fixture).verdict(for: modules)?.state == .review)
    }

    @Test func everyKindOfBuildFolderIsRecognised() throws {
        let fixture = try DiskMapFixture()
        try fixture.text("Projects/web/package.json", "{}")
        try fixture.file("Projects/web/node_modules/a/index.js")
        try fixture.file("Projects/web/dist/bundle.js")
        try fixture.file("Projects/web/.next/cache/page.js")
        try fixture.text("Projects/web/.gitignore", "dist\n")
        try fixture.text("Projects/swift/Package.swift", "")
        try fixture.file("Projects/swift/.build/debug/app")
        try fixture.text("Projects/android/build.gradle.kts", "")
        try fixture.file("Projects/android/build/outputs/app.apk")
        try fixture.file("Projects/py/.venv/lib/site.py")
        try fixture.text("Projects/py/.venv/pyvenv.cfg", "home = /usr/bin")
        try fixture.text("Projects/py/requirements.txt", "requests")
        try fixture.text("Projects/java/pom.xml", "<project/>")
        try fixture.file("Projects/java/target/classes/A.class")
        fixture.age("Projects", days: 120)
        let c = classifier(fixture)
        let expected = [
            "Projects/web/node_modules": "build-node-modules", "Projects/web/dist": "build-output",
            "Projects/web/.next": "build-web", "Projects/swift/.build": "build-swift",
            "Projects/android/build": "build-gradle", "Projects/py/.venv": "build-venv",
            "Projects/java/target": "build-maven",
        ]
        for (path, pattern) in expected {
            let verdict = c.verdict(for: fixture.url(path))
            #expect(verdict?.state == .safe, "\(path)")
            #expect(verdict?.pattern == pattern, "\(path)")
        }
    }

    @Test func buildFolderNamesMeanNothingInsideLibraryOrHiddenFolders() throws {
        let fixture = try DiskMapFixture()
        for base in ["Library/Application Support/Editor/extension", ".vscode/extensions/tool"] {
            try fixture.text(base + "/package.json", "{}")
            try fixture.file(base + "/node_modules/dep/index.js")
            fixture.age(base, days: 300)
        }
        let c = classifier(fixture)
        #expect(c.verdict(for: fixture.url("Library/Application Support/Editor/extension/node_modules")) == nil)
        #expect(c.verdict(for: fixture.url(".vscode/extensions/tool/node_modules")) == nil)
    }

    @Test func settingsDecideWhereProjectsAreAndHowOldStaleIs() throws {
        let fixture = try DiskMapFixture()
        for base in ["Projects/a", "Work/b"] {
            try fixture.text(base + "/Cargo.toml", "")
            try fixture.file(base + "/target/debug/app")
            fixture.age(base, days: 40)
        }
        // Only ~/Work is searched for projects.
        let narrowed = classifier(fixture) { $0.projectFolders = ["~/Work"] }
        #expect(narrowed.verdict(for: fixture.url("Projects/a/target")) == nil)
        #expect(narrowed.verdict(for: fixture.url("Work/b/target"))?.state == .safe)
        // Forty days is not stale when stale starts at sixty.
        let patient = classifier(fixture) { $0.staleBuildFolderDays = 60 }
        #expect(patient.verdict(for: fixture.url("Projects/a/target"))?.state == .review)
    }

    @Test func everythingScopeMakesFreshBuildFoldersSafeToo() throws {
        let fixture = try DiskMapFixture()
        try fixture.text("Projects/new/Cargo.toml", "")
        try fixture.file("Projects/new/target/debug/app")
        let c = classifier(fixture) { $0.developerScope = .everything }
        #expect(c.verdict(for: fixture.url("Projects/new/target"))?.state == .safe)
    }

    @Test func excludedPathsAreNeverClassified() throws {
        let fixture = try DiskMapFixture()
        try fixture.text("Projects/old/Cargo.toml", "")
        try fixture.file("Projects/old/target/debug/app")
        fixture.age("Projects/old", days: 90)
        try fixture.file("Library/Caches/com.example.app/data.bin")
        let c = classifier(fixture) { $0.exclusions = ["~/Projects/old", "~/Library/Caches/com.example.app"] }
        #expect(c.verdict(for: fixture.url("Projects/old/target")) == nil)
        #expect(c.verdict(for: fixture.url("Library/Caches/com.example.app/data.bin")) == nil)
        // The rest of Caches is still what it is.
        #expect(c.verdict(for: fixture.url("Library/Caches"))?.state == .safe)
        // The disk ignores case, and so does the engine that honours the exclusions.
        let typed = classifier(fixture) { $0.exclusions = ["~/projects/OLD"] }
        #expect(typed.verdict(for: fixture.url("Projects/old/target")) == nil)
    }

    // MARK: - Xcode

    private func simulator(_ fixture: DiskMapFixture, _ id: String, _ plist: [String: Any]?) throws {
        let base = "Library/Developer/CoreSimulator/Devices/\(id)"
        try fixture.file(base + "/data/Library/app.bin")
        if let plist {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            try data.write(to: fixture.url(base + "/device.plist"))
        }
    }

    @Test func simulatorsAreJudgedByWhenTheyWereLastStarted() throws {
        let fixture = try DiskMapFixture()
        let longAgo = Date().addingTimeInterval(-100 * 86_400)
        let yesterday = Date().addingTimeInterval(-86_400)
        try simulator(fixture, "OLD-BOOTED", ["lastBootedAt": longAgo, "state": 1])
        try simulator(fixture, "OLD-USED", ["lastUsedAt": longAgo, "state": 1])
        try simulator(fixture, "RECENT", ["lastUsedAt": yesterday, "state": 1])
        try simulator(fixture, "RUNNING", ["lastUsedAt": longAgo, "state": 3])
        try simulator(fixture, "NEVER", ["state": 1])
        try simulator(fixture, "NO-PLIST", nil)
        // Made long ago and never started: it counts from the day it was made.
        try simulator(fixture, "NEVER-OLD", ["state": 1])
        fixture.age("Library/Developer/CoreSimulator/Devices/NEVER-OLD", days: 100)
        let c = classifier(fixture)
        func state(_ id: String) -> SafetyState? {
            c.verdict(for: fixture.url("Library/Developer/CoreSimulator/Devices/\(id)"))?.state
        }
        #expect(state("OLD-BOOTED") == .safe)
        #expect(state("OLD-USED") == .safe)
        #expect(state("NEVER-OLD") == .safe)
        // Anything Sauber cannot be sure about stays.
        #expect(state("RECENT") == nil)
        #expect(state("RUNNING") == nil)
        #expect(state("NEVER") == nil)
        #expect(state("NO-PLIST") == nil)
    }

    @Test func onlyOlderDeviceSupportIsSafe() throws {
        let fixture = try DiskMapFixture()
        let base = "Library/Developer/Xcode/iOS DeviceSupport"
        try fixture.file(base + "/iPhone18,2 26.1 (23B85)/Symbols/dyld")
        try fixture.file(base + "/iPhone17,1 27.2.1 (24B156)/Symbols/dyld")
        try fixture.file(base + "/iPhone18,2 27.2.1 (24B156)/Symbols/dyld")
        try fixture.file("Library/Developer/Xcode/watchOS DeviceSupport/Watch7,1 12.0 (23R1)/Symbols/dyld")
        let c = classifier(fixture)
        #expect(c.verdict(for: fixture.url(base + "/iPhone18,2 26.1 (23B85)"))?.state == .safe)
        #expect(c.verdict(for: fixture.url(base + "/iPhone17,1 27.2.1 (24B156)")) == nil)
        #expect(c.verdict(for: fixture.url(base + "/iPhone18,2 27.2.1 (24B156)")) == nil)
        // The only version there is stays.
        #expect(c.verdict(for: fixture.url("Library/Developer/Xcode/watchOS DeviceSupport/Watch7,1 12.0 (23R1)")) == nil)
    }

    @Test func versionsAreReadFromFolderNames() {
        #expect(DiskMapClassifier.version(in: "iPhone18,2 26.1 (23B85)") == [26, 1])
        #expect(DiskMapClassifier.version(in: "17.4 (21E219) arm64e") == [17, 4])
        #expect(DiskMapClassifier.version(in: "Notes") == [])
        #expect(DiskMapClassifier.isNewer([27, 2, 1], than: [27, 2]))
        #expect(DiskMapClassifier.isNewer([27], than: [26, 9]))
        #expect(!DiskMapClassifier.isNewer([26, 1], than: [26, 1, 0]))
    }

    // MARK: - Containers

    @Test func onlyStoppedColimaProfilesAreWorthALook() throws {
        let fixture = try DiskMapFixture()
        // Running: the pid file names a process that is alive (this one).
        try fixture.text(".colima/_lima/colima/lima.yaml", "vmType: vz")
        try fixture.text(".colima/_lima/colima/ha.pid", "\(getpid())\n")
        try fixture.file(".colima/_lima/colima/disk", bytes: 16_384)
        try fixture.file(".colima/_lima/_disks/colima/datadisk", bytes: 16_384)
        try fixture.text(".colima/_lima/_disks/colima/in_use_by", "colima")
        // Stopped: no pid file.
        try fixture.text(".colima/_lima/colima-build/lima.yaml", "vmType: vz")
        try fixture.file(".colima/_lima/colima-build/disk", bytes: 16_384)
        try fixture.file(".colima/_lima/_disks/colima-build/datadisk", bytes: 16_384)
        // A pid file that says nothing readable: left alone.
        try fixture.text(".colima/_lima/colima-odd/lima.yaml", "vmType: vz")
        try fixture.text(".colima/_lima/colima-odd/ha.pid", "not a number")
        // Not a profile at all.
        try fixture.file(".colima/_lima/_config/user")
        let c = classifier(fixture)
        func state(_ path: String) -> SafetyState? { c.verdict(for: fixture.url(".colima/_lima/" + path))?.state }
        #expect(state("colima") == nil)
        #expect(state("_disks/colima") == nil)
        #expect(state("colima-build") == .review)
        #expect(state("_disks/colima-build") == .review)
        #expect(state("colima-odd") == nil)
        #expect(state("_config") == nil)
        #expect(c.verdict(for: fixture.url(".colima/_lima/colima-build"))?.section == .developer)
    }

    // MARK: - The user's own files

    @Test func largeFilesAreWorthALookOnlyWhenTheyAreOld() throws {
        let fixture = try DiskMapFixture()
        try fixture.file("Movies/old-recording.mov", bytes: 65_536)
        fixture.age("Movies/old-recording.mov", days: 400)
        try fixture.file("Movies/new-recording.mov", bytes: 65_536)
        try fixture.file("Movies/old-note.txt", bytes: 4096)
        fixture.age("Movies/old-note.txt", days: 400)
        // A big old file that belongs to an app is not the user's to judge.
        try fixture.file("Library/Application Support/App/big.db", bytes: 65_536)
        fixture.age("Library/Application Support/App/big.db", days: 400)
        try fixture.file("Pictures/Photos Library.photoslibrary/originals/big.heic", bytes: 65_536)
        fixture.age("Pictures/Photos Library.photoslibrary/originals/big.heic", days: 400)
        // Nor is a repository's history, however big its packs are.
        let pack = "Projects/app/.git/objects/pack/pack-1.pack"
        try fixture.file(pack, bytes: 65_536)
        fixture.age(pack, days: 400)
        let c = classifier(fixture)
        #expect(c.verdict(for: fixture.url(pack)) == nil)
        let old = c.verdict(for: fixture.url("Movies/old-recording.mov"))
        #expect(old?.state == .review)
        #expect(old?.section == .largeFiles)
        #expect(c.verdict(for: fixture.url("Movies/new-recording.mov")) == nil)
        #expect(c.verdict(for: fixture.url("Movies/old-note.txt")) == nil)
        #expect(c.verdict(for: fixture.url("Library/Application Support/App/big.db")) == nil)
        #expect(c.verdict(for: fixture.url("Pictures/Photos Library.photoslibrary/originals/big.heic")) == nil)
    }

    @Test func oldInstallersInDownloadsAreWorthALook() throws {
        let fixture = try DiskMapFixture()
        try fixture.file("Downloads/Tool-1.2.dmg")
        fixture.age("Downloads/Tool-1.2.dmg", days: 60)
        try fixture.file("Downloads/Fresh.pkg")
        try fixture.file("Downloads/receipt.pdf")
        fixture.age("Downloads/receipt.pdf", days: 60)
        try fixture.file("Documents/Tool-1.2.dmg")
        fixture.age("Documents/Tool-1.2.dmg", days: 60)
        let c = classifier(fixture)
        let installer = c.verdict(for: fixture.url("Downloads/Tool-1.2.dmg"))
        #expect(installer?.state == .review)
        #expect(installer?.section == .largeFiles)
        #expect(installer?.pattern == "old-installers")
        #expect(c.verdict(for: fixture.url("Downloads/Fresh.pkg")) == nil)
        #expect(c.verdict(for: fixture.url("Downloads/receipt.pdf")) == nil)
        // Outside Downloads a small disk image is just a file.
        #expect(c.verdict(for: fixture.url("Documents/Tool-1.2.dmg")) == nil)
    }

    // MARK: - Agreement with the cleaning engine

    @Test func nothingTheEngineRefusesIsEverCalledClearable() throws {
        let fixture = try DiskMapFixture()
        let paths = [
            "Library/Caches/a/b", "Library/Logs/a.log", ".gradle/caches/x", "Projects/old/target/debug/app",
            "Movies/old.mov", "Downloads/Old.dmg", ".colima/_lima/colima-build/disk",
        ]
        try fixture.text("Projects/old/Cargo.toml", "")
        try fixture.text(".colima/_lima/colima-build/lima.yaml", "")
        for path in paths { try fixture.file(path, bytes: 65_536) }
        for top in ["Projects", "Movies", "Downloads"] { fixture.age(top, days: 500) }
        let context = fixture.context()
        let c = DiskMapClassifier(env: context.env, settings: context.settings.value)
        let safety = PathSafety(env: context.env)
        var checked = 0
        FSScan.walk(fixture.home) { e in
            guard e.depth > 0, let verdict = c.verdict(for: e.url), verdict.state != .keep else { return .proceed }
            checked += 1
            let allowed = safety.isSafe(e.url, method: .deleteContents) || safety.isSafe(e.url, method: .trash)
                || safety.isSafe(e.url, method: .delete)
            #expect(allowed, "\(e.path)")
            return .proceed
        }
        #expect(checked >= paths.count)
    }
}
