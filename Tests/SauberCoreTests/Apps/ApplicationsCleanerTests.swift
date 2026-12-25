import Foundation
import Testing
@testable import SauberCore

/// Uninstall, reset and leftover removal, on fixtures in a temporary folder. What goes to
/// the Trash goes to ".Trash" in the stand-in home, never the real one.
@Suite struct ApplicationsCleanerTests {
    /// Foo with a cache, a preference file, support files and a folder of the user's own
    /// documents, beside a neighbour whose ID differs by one character.
    private func fooFixture() throws -> AppsFixture {
        let f = try AppsFixture()
        try f.app("Foo", id: "com.foo.app")
        try f.file("Library/Caches/com.foo.app/cache", bytes: 20_000)
        try f.file("Library/Preferences/com.foo.app.plist")
        try f.file("Library/Application Support/Foo/database", bytes: 30_000)
        try f.file("Documents/Foo/letter", bytes: 10_000)
        try f.file("Library/Caches/com.foo.app2/cache")
        try f.file("Library/Preferences/com.foo.app2.plist")
        return f
    }

    private func foo(_ context: AppContext) async throws -> InstalledApp {
        let report = await ApplicationsScanner(context: context, probes: .offline).scan()
        return try #require(report.apps.first { $0.name == "Foo" })
    }

    /// The parts that are ticked when the user changes nothing.
    private func ticked(_ app: InstalledApp) -> Set<String> {
        Set(app.parts.filter(\.selected).map(\.id))
    }

    // MARK: - Uninstall

    @Test func aDryRunChangesNothing() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        let context = f.context()
        let app = try await foo(context)

        let result = await ApplicationsCleaner(context: context).uninstall(app, parts: ticked(app), dryRun: true)
        #expect(result.problems.isEmpty)
        #expect(result.removedApps == [app.id])
        #expect(result.summary.freedBytes == app.defaultRemovalBytes)
        #expect(FSScan.exists(app.url))
        #expect(f.exists("Library/Caches/com.foo.app"))
        #expect(f.exists("Library/Preferences/com.foo.app.plist"))
        #expect(await context.journal.restorable().isEmpty)
    }

    @Test func uninstallMovesTheAppAndItsTickedPartsToTheTrash() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        let context = f.context()
        let app = try await foo(context)
        let asked = Recorder<String>()
        let cleaner = ApplicationsCleaner(context: context, resetPermissions: { await asked.add($0) })

        let result = await cleaner.uninstall(app, parts: ticked(app))
        let trashed = await context.journal.restorable()

        #expect(result.problems.isEmpty)
        #expect(result.removedApps == [app.id])
        #expect(result.removedParts[app.id] == ["bundle", "support", "caches", "preferences"])
        #expect(!FSScan.exists(app.url))
        #expect(!f.exists("Library/Caches/com.foo.app"))
        #expect(!f.exists("Library/Preferences/com.foo.app.plist"))
        #expect(!f.exists("Library/Application Support/Foo"))
        // The user's own files stay, and so does everything of the neighbour.
        #expect(f.exists("Documents/Foo/letter"))
        #expect(f.exists("Library/Caches/com.foo.app2/cache"))
        #expect(f.exists("Library/Preferences/com.foo.app2.plist"))
        // Everything went to the Trash and was noted for putting back.
        #expect(Set(trashed.map { URL(fileURLWithPath: $0.original).lastPathComponent }) == ["Foo.app", "com.foo.app", "com.foo.app.plist", "Foo"])
        #expect(result.summary.freedBytes == app.defaultRemovalBytes)
        // macOS was asked to forget the app's permissions, once, after the app had gone.
        #expect(await asked.values == ["com.foo.app"])
        let log = await context.log.entries()
        #expect(log.contains { $0.title == "Uninstall Foo" })
    }

    @Test func tickedFilesOfTheUserGoOnlyWhenTicked() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        let context = f.context()
        let app = try await foo(context)
        let own = try #require(app.parts.first { $0.isYourFiles })

        let result = await ApplicationsCleaner(context: context, resetPermissions: nil)
            .uninstall(app, parts: ticked(app).union([own.id]))
        #expect(result.problems.isEmpty)
        #expect(!f.exists("Documents/Foo"))
    }

    @Test func anOpenAppIsLeftAlone() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        // The scan saw it closed; it was opened afterwards.
        let app = try await foo(f.context())
        let context = f.context(running: ["com.foo.app"])
        let asked = Recorder<String>()

        let result = await ApplicationsCleaner(context: context, resetPermissions: { await asked.add($0) })
            .uninstall(app, parts: ticked(app))
        #expect(result.problems.count == 1)
        #expect(result.removedApps.isEmpty)
        #expect(FSScan.exists(app.url))
        #expect(f.exists("Library/Caches/com.foo.app/cache"))
        #expect(await asked.values.isEmpty)
        #expect(await context.journal.restorable().isEmpty)

        let reset = await ApplicationsCleaner(context: context, resetPermissions: nil).reset(app, parts: ticked(app))
        #expect(reset.problems.count == 1)
        #expect(f.exists("Library/Caches/com.foo.app/cache"))
    }

    @Test func protectedAppsAreRefused() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Terminal", id: "com.apple.Terminal")
        try f.app("Sauber", id: AppInfo.bundleID)
        try f.file("Library/Caches/com.apple.Terminal/cache")
        let context = f.context()
        let report = await ApplicationsScanner(context: context, probes: .offline).scan()
        let cleaner = ApplicationsCleaner(context: context, resetPermissions: nil)

        for app in report.apps {
            let all = Set(app.parts.map(\.id))
            let uninstall = await cleaner.uninstall(app, parts: all)
            let reset = await cleaner.reset(app, parts: all)
            #expect(uninstall.problems.count == 1)
            #expect(reset.problems.count == 1)
            #expect(uninstall.removedApps.isEmpty)
            #expect(FSScan.exists(app.url))
        }
        #expect(f.exists("Library/Caches/com.apple.Terminal/cache"))
        #expect(await context.journal.restorable().isEmpty)
    }

    @Test func theDataStaysWhenTheAppCannotBeMoved() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        // An app in a place the engine refuses to move things from.
        let url = try f.app("Deep", id: "com.example.deep", folder: "Applications/Vendor")
        try f.file("Library/Caches/com.example.deep/cache")
        let context = f.context()
        let info = try #require(AppBundleReader.info(url))
        let parts = AppFootprint(env: context.env, index: LibraryIndex(env: context.env)).parts(for: info)
        let app = InstalledApp(
            id: url.path, name: "Deep", bundleID: "com.example.deep", version: "1.0", vendor: "Unsigned", url: url, parts: parts)
        #expect(parts.first?.blocked != nil)

        let result = await ApplicationsCleaner(context: context, resetPermissions: nil)
            .uninstall(app, parts: Set(parts.map(\.id)))
        #expect(result.problems.count == 1)
        #expect(result.removedApps.isEmpty)
        #expect(FSScan.exists(url))
        // The app could not go, so nothing of it went.
        #expect(f.exists("Library/Caches/com.example.deep/cache"))
        #expect(await context.journal.restorable().isEmpty)
    }

    @Test func anAppThatChangedSinceTheScanIsRefused() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        let context = f.context()
        let app = try await foo(context)
        // Something else is at the path now.
        try f.write(plist: ["CFBundleIdentifier": "com.someone.else", "CFBundleName": "Foo"],
                    to: app.url.appendingPathComponent("Contents/Info.plist"))

        let result = await ApplicationsCleaner(context: context, resetPermissions: nil).uninstall(app, parts: ticked(app))
        #expect(result.problems.count == 1)
        #expect(FSScan.exists(app.url))
        #expect(f.exists("Library/Caches/com.foo.app/cache"))
    }

    @Test func partsSauberKeepsStayWhateverIsTicked() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        let context = f.context()
        context.settings.update { $0.exclusions = ["~/Library/Caches/com.foo.app"] }
        let app = try await foo(context)
        #expect(app.parts.first { $0.kind == .caches }?.blocked != nil)

        let result = await ApplicationsCleaner(context: context, resetPermissions: nil)
            .uninstall(app, parts: Set(app.parts.map(\.id)).subtracting(app.parts.filter(\.isYourFiles).map(\.id)))
        #expect(result.problems.isEmpty)
        #expect(!FSScan.exists(app.url))
        #expect(f.exists("Library/Caches/com.foo.app/cache"))
        #expect(result.removedParts[app.id]?.contains("caches") == false)
    }

    @Test func systemFilesGoThroughTheHelperAndOnlyWhenTicked() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        try f.systemFile("Library/Application Support/com.foo.app/shared")
        try f.systemFile("Library/PrivilegedHelperTools/com.foo.app.helper")
        let helper = RecordingHelper()
        let context = f.context(helper: helper)
        let app = try await foo(context)
        let system = try #require(app.parts.first { $0.kind == .system })

        // Not ticked: the helper is never asked.
        let dry = await ApplicationsCleaner(context: context, resetPermissions: nil).uninstall(app, parts: ticked(app), dryRun: true)
        #expect(dry.problems.isEmpty)
        #expect(await helper.asked.values.isEmpty)

        let result = await ApplicationsCleaner(context: context, resetPermissions: nil)
            .uninstall(app, parts: ticked(app).union([system.id]))
        #expect(result.problems.isEmpty)
        #expect(result.removedParts[app.id]?.contains("system") == true)
        // The helper was asked for exactly the two paths, each as "remove this leftover".
        let asked = await helper.asked.values
        let askedPaths = asked.compactMap { task -> String? in
            if case .removeSystemLeftover(let path) = task { return path }
            return nil
        }
        #expect(asked.count == 2)
        #expect(askedPaths.sorted() == system.paths.map(\.path).sorted())
    }

    // MARK: - Reset

    @Test func resetMovesTheDataAndKeepsTheAppAndTheUsersFiles() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        let context = f.context()
        let app = try await foo(context)

        // Even with everything ticked, a reset takes neither the app nor the user's files.
        let result = await ApplicationsCleaner(context: context, resetPermissions: nil)
            .reset(app, parts: Set(app.parts.map(\.id)))

        #expect(result.problems.isEmpty)
        #expect(result.removedApps.isEmpty)
        #expect(result.removedParts[app.id] == ["support", "caches", "preferences"])
        #expect(FSScan.exists(app.url))
        #expect(f.exists("Documents/Foo/letter"))
        #expect(!f.exists("Library/Caches/com.foo.app"))
        #expect(!f.exists("Library/Preferences/com.foo.app.plist"))
        #expect(!f.exists("Library/Application Support/Foo"))
        #expect(f.exists("Library/Caches/com.foo.app2/cache"))
        let log = await context.log.entries()
        #expect(log.contains { $0.title == "Reset Foo" })
    }

    @Test func resetKeepsWhatWasInstalledWithTheApp() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        try f.plist("Library/LaunchAgents/com.foo.app.agent.plist", ["Label": "com.foo.app.agent"])
        try f.systemFile("Library/PrivilegedHelperTools/com.foo.app.helper")
        let helper = RecordingHelper()
        let context = f.context(helper: helper)
        let app = try await foo(context)
        let result = await ApplicationsCleaner(context: context, resetPermissions: nil).reset(app, parts: Set(app.parts.map(\.id)))
        #expect(result.problems.isEmpty)
        #expect(!f.exists("Library/Caches/com.foo.app"))
        #expect(f.exists("Library/LaunchAgents/com.foo.app.agent.plist"))
        #expect(await helper.asked.values.isEmpty)
    }

    // MARK: - A report that is wrong

    @Test func aPathThatIsNotTheAppsIsNeverRemoved() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        let context = f.context()
        var app = try await foo(context)
        // A part that names a neighbour's cache and a folder of the user's.
        app.parts.append(AppPart(
            id: "caches2", kind: .caches, title: "Caches", evidence: "",
            paths: [f.home.appendingPathComponent("Library/Caches/com.foo.app2"), f.home.appendingPathComponent("Documents/Foo")],
            bytes: 1, selected: true))
        let result = await ApplicationsCleaner(context: context, resetPermissions: nil).uninstall(app, parts: ["bundle", "caches2"])
        #expect(result.removedApps == [app.id])
        #expect(result.problems.count == 1)
        #expect(f.exists("Library/Caches/com.foo.app2/cache"))
        #expect(f.exists("Documents/Foo/letter"))

        // The same for a leftover that points somewhere else.
        let forged = Leftover(id: "com.gone.app", name: "Gone", places: [
            Leftover.Place(url: f.home.appendingPathComponent("Documents/Foo"), title: "", evidence: "", bytes: 1),
        ])
        let second = await ApplicationsCleaner(context: context).removeLeftovers([forged])
        #expect(second.removedLeftovers.isEmpty)
        #expect(second.problems.count == 1)
        #expect(f.exists("Documents/Foo/letter"))
    }

    @Test func anAppleAppIsRefusedWhateverTheReportSays() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        let url = try f.app("Terminal", id: "com.apple.Terminal")
        let context = f.context()
        let app = InstalledApp(
            id: url.path, name: "Terminal", bundleID: "com.apple.Terminal", version: "1.0", vendor: "Apple", url: url)
        let result = await ApplicationsCleaner(context: context, resetPermissions: nil).uninstall(app, parts: [])
        #expect(result.problems.count == 1)
        #expect(FSScan.exists(url))
    }

    @Test func dataThatChangedSinceTheScanStays() async throws {
        let f = try fooFixture()
        defer { f.remove() }
        let context = f.context()
        let app = try await foo(context)
        // A database appeared in its support files, and another copy of the app was installed.
        try f.file("Library/Application Support/Foo/PG_VERSION")
        let result = await ApplicationsCleaner(context: context, resetPermissions: nil).reset(app, parts: ["support"])
        #expect(result.problems.count == 1)
        #expect(f.exists("Library/Application Support/Foo/database"))
        try f.app("Foo", id: "com.foo.app", folder: "Applications/Suite")
        let second = await ApplicationsCleaner(context: context, resetPermissions: nil).reset(app, parts: ["caches"])
        #expect(second.problems.count == 1)
        #expect(f.exists("Library/Caches/com.foo.app/cache"))
    }

    // MARK: - Leftovers

    @Test func leftoversGoToTheTrash() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.file("Library/Caches/com.gone.app/cache", bytes: 2_000_000)
        try f.file("Library/Preferences/com.gone.app.plist")
        try f.file("Library/Caches/com.gone.app2/cache")
        for path in ["Library/Caches/com.gone.app", "Library/Preferences/com.gone.app.plist"] { try f.age(path, days: 90) }
        let context = f.context()
        let report = await ApplicationsScanner(context: context, probes: .offline).scan()
        let leftover = try #require(report.leftovers.first { $0.id == "com.gone.app" })
        #expect(report.leftovers.count == 1)

        let dry = await ApplicationsCleaner(context: context).removeLeftovers([leftover], dryRun: true)
        #expect(dry.removedLeftovers == ["com.gone.app"])
        #expect(dry.summary.freedBytes == leftover.bytes)
        #expect(f.exists("Library/Caches/com.gone.app/cache"))

        let result = await ApplicationsCleaner(context: context).removeLeftovers([leftover])
        let trashed = await context.journal.restorable()
        #expect(result.problems.isEmpty)
        #expect(result.removedLeftovers == ["com.gone.app"])
        #expect(!f.exists("Library/Caches/com.gone.app"))
        #expect(!f.exists("Library/Preferences/com.gone.app.plist"))
        #expect(f.exists("Library/Caches/com.gone.app2/cache"))
        #expect(trashed.count == 2)
    }

    @Test func aLeftoverWhoseAppIsOpenAfterAllIsLeftAlone() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.file("Library/Caches/com.gone.app/cache", bytes: 2_000_000)
        try f.file("Library/Preferences/com.gone.app.plist")
        for path in ["Library/Caches/com.gone.app", "Library/Preferences/com.gone.app.plist"] { try f.age(path, days: 90) }
        let scanned = f.context()
        let report = await ApplicationsScanner(context: scanned, probes: .offline).scan()
        let leftover = try #require(report.leftovers.first)

        let context = f.context(running: ["com.gone.app"])
        let result = await ApplicationsCleaner(context: context).removeLeftovers([leftover])
        #expect(result.removedLeftovers.isEmpty)
        #expect(result.problems.count == 1)
        #expect(f.exists("Library/Caches/com.gone.app/cache"))
    }

    @Test func aLeftoverWhoseAppIsBackIsLeftAlone() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.file("Library/Caches/com.gone.app/cache", bytes: 2_000_000)
        try f.file("Library/Preferences/com.gone.app.plist")
        for path in ["Library/Caches/com.gone.app", "Library/Preferences/com.gone.app.plist"] { try f.age(path, days: 90) }
        let context = f.context()
        let report = await ApplicationsScanner(context: context, probes: .offline).scan()
        let leftover = try #require(report.leftovers.first)

        // Installed again after the scan: the files are its own now.
        try f.app("Gone", id: "com.gone.app")
        let result = await ApplicationsCleaner(context: context).removeLeftovers([leftover])
        #expect(result.removedLeftovers.isEmpty)
        #expect(result.problems.count == 1)
        #expect(f.exists("Library/Caches/com.gone.app/cache"))
        #expect(f.exists("Library/Preferences/com.gone.app.plist"))
    }

    @Test func dataThatIsNotTickedStaysWhenItsAppGoes() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Paper", id: "com.example.paper")
        try f.file("Library/Containers/com.example.paper/Data/Documents/novel.txt")
        try f.app("Machines", id: "com.example.machines")
        try f.file("Library/Containers/com.example.machines/Data/disk.qcow2")
        let context = f.context()
        let report = await ApplicationsScanner(context: context, probes: .offline).scan()
        let cleaner = ApplicationsCleaner(context: context, resetPermissions: nil)

        let paper = try #require(report.apps.first { $0.name == "Paper" })
        let first = await cleaner.uninstall(paper, parts: ticked(paper))
        #expect(first.removedApps == [paper.id])
        #expect(f.exists("Library/Containers/com.example.paper/Data/Documents/novel.txt"))

        // A disk image of a virtual machine stays even if everything is ticked.
        let machines = try #require(report.apps.first { $0.name == "Machines" })
        let second = await cleaner.uninstall(machines, parts: Set(machines.parts.map(\.id)))
        #expect(second.removedApps == [machines.id])
        #expect(f.exists("Library/Containers/com.example.machines/Data/disk.qcow2"))
    }

    // MARK: - The demo

    @Test func inTheDemoNothingIsTouched() async {
        let context = AppContext.demo()
        let report = ApplicationsReport.demo()
        let app = report.apps[1]
        let cleaner = ApplicationsCleaner(context: context)
        #expect(cleaner.resetPermissions == nil)

        let all = Set(app.parts.map(\.id))
        for result in [
            await cleaner.uninstall(app, parts: all),
            await cleaner.reset(app, parts: all),
            await cleaner.removeLeftovers(report.leftovers),
        ] {
            #expect(result.summary.outcomes.isEmpty)
            #expect(result.removedApps.isEmpty)
            #expect(result.removedParts.isEmpty)
            #expect(result.removedLeftovers.isEmpty)
            #expect(result.problems.isEmpty)
        }
    }
}
