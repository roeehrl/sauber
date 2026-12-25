import Foundation
import Testing
@testable import SauberCore

@Suite struct ApplicationsScannerTests {
    private func scan(_ context: AppContext, _ probes: ApplicationsProbes = .offline) async -> ApplicationsReport {
        await ApplicationsScanner(context: context, probes: probes).scan()
    }

    /// Every path of an app's parts, as shown, sorted.
    private func paths(_ app: InstalledApp?, _ context: AppContext) -> [String] {
        (app?.parts ?? []).flatMap(\.paths).map { context.env.display($0) }.sorted()
    }

    // MARK: - Finding apps

    @Test func findsAppsInTheThreeFoldersAndNowhereElse() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Top", id: "com.example.top")
        try f.app("Tool", id: "com.example.tool", folder: "Applications/Utilities")
        try f.app("Mine", id: "com.example.mine", folder: "home/Applications")
        // Not listed: an app deeper down, a bundle with no Info.plist, and a link to an app.
        try f.app("Deep", id: "com.example.deep", folder: "Applications/Vendor")
        try f.app("Broken", id: nil)
        let elsewhere = try f.app("Elsewhere", id: "com.example.elsewhere", folder: "home/Hidden")
        try FileManager.default.createSymbolicLink(
            at: f.base.appendingPathComponent("Applications/Linked.app"), withDestinationURL: elsewhere)

        let report = await scan(f.context())
        #expect(Set(report.apps.map(\.name)) == ["Top", "Tool", "Mine"])
        #expect(report.totals.items == 3)
        #expect(report.apps.allSatisfy { $0.totalBytes > 0 })
        #expect(report.totals.foundBytes == report.apps.reduce(0) { $0 + $1.totalBytes })
    }

    @Test func readsNameVersionAndWhereItCameFrom() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Shop", id: "com.vendor.shop", version: "4.2", build: "420", store: true)
        try f.app("Signed", id: "com.vendor.signed", version: "1.5")
        try f.app("Plain", id: "org.example.plain")
        let probes = ApplicationsProbes(signature: { url in
            url.lastPathComponent == "Signed.app"
                ? AppSignature(teamID: "ABCDE12345", organization: "Example Software LLC", summary: nil) : nil
        })

        let report = await scan(f.context(), probes)
        let shop = try #require(report.apps.first { $0.name == "Shop" })
        #expect(shop.bundleID == "com.vendor.shop")
        #expect(shop.version == "4.2")
        #expect(shop.build == "420")
        #expect(shop.source == .appStore)
        #expect(shop.vendor == "Mac App Store")
        let signed = try #require(report.apps.first { $0.name == "Signed" })
        #expect(signed.vendor == "Example Software")
        #expect(signed.teamID == "ABCDE12345")
        #expect(signed.source == .direct)
        #expect(report.apps.first { $0.name == "Plain" }?.vendor == "Unsigned")
    }

    // MARK: - What belongs to an app

    @Test func findsEveryPartOfAnAppAndNothingOfItsNeighbours() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Foo", id: "com.foo.app")
        try f.app("Foo Two", id: "com.foo.app2")
        try f.app("Notes", id: "com.example.notes")
        try f.app("Notesnook", id: "com.streetwriters.notesnook")
        let uuid = "0A1B2C3D-1111-2222-3333-444455556666"
        for path in [
            "Library/Containers/com.foo.app/Data/file", "Library/Containers/com.foo.app2/Data/file",
            "Library/Application Support/com.foo.app/db", "Library/Application Support/Foo/settings",
            "Library/Application Support/Foo Two/settings",
            "Library/Application Support/Notes/a", "Library/Application Support/Notesnook/a",
            "Library/Caches/com.foo.app/c", "Library/Caches/com.foo.app2/c", "Library/Caches/com.foo.app.helper/c",
            "Library/Preferences/com.foo.app.plist", "Library/Preferences/com.foo.app2.plist",
            "Library/Preferences/com.foo.app.helper.plist", "Library/Preferences/ByHost/com.foo.app.\(uuid).plist",
            "Library/Saved Application State/com.foo.app.savedState/windows",
            "Library/HTTPStorages/com.foo.app/storage", "Library/HTTPStorages/com.foo.app.binarycookies",
            "Library/WebKit/com.foo.app/site", "Library/Logs/Foo/today.log", "Library/Application Scripts/com.foo.app/script",
            "Movies/Foo Library.foolib/clip", "Documents/Foo/letter", "Documents/Foolish/letter",
        ] {
            try f.file(path)
        }
        try f.plist("Library/LaunchAgents/com.foo.app.agent.plist", ["Label": "com.foo.app.agent"])
        try f.plist("Library/LaunchAgents/com.foo.app2.plist", ["Label": "com.foo.app2"])

        let context = f.context()
        let report = await scan(context)
        let foo = try #require(report.apps.first { $0.name == "Foo" })

        #expect(paths(foo, context) == [
            "/Applications/Foo.app",
            "~/Documents/Foo",
            "~/Library/Application Scripts/com.foo.app",
            "~/Library/Application Support/Foo",
            "~/Library/Application Support/com.foo.app",
            "~/Library/Caches/com.foo.app",
            "~/Library/Containers/com.foo.app",
            "~/Library/HTTPStorages/com.foo.app",
            "~/Library/HTTPStorages/com.foo.app.binarycookies",
            "~/Library/LaunchAgents/com.foo.app.agent.plist",
            "~/Library/Logs/Foo",
            "~/Library/Preferences/ByHost/com.foo.app.\(uuid).plist",
            "~/Library/Preferences/com.foo.app.plist",
            "~/Library/Saved Application State/com.foo.app.savedState",
            "~/Library/WebKit/com.foo.app",
            "~/Movies/Foo Library.foolib",
        ].sorted())
        #expect(foo.parts.first?.kind == .bundle)
        #expect(foo.parts.first?.title == "Foo.app")
        #expect(foo.parts.first?.evidence == "/Applications")
        #expect(foo.parts.first { $0.kind == .preferences }?.evidence == "~/Library/Preferences")
        #expect(foo.parts.first { $0.kind == .container }?.evidence == "~/Library/Containers/com.foo.app")
        #expect(foo.parts.allSatisfy { $0.bytes > 0 && $0.blocked == nil })
        #expect(foo.hasOtherCopy == false)

        // The near misses went to their own apps, or to nobody.
        let two = report.apps.first { $0.name == "Foo Two" }
        #expect(paths(two, context) == [
            "/Applications/Foo Two.app",
            "~/Library/Application Support/Foo Two",
            "~/Library/Caches/com.foo.app2",
            "~/Library/Containers/com.foo.app2",
            "~/Library/LaunchAgents/com.foo.app2.plist",
            "~/Library/Preferences/com.foo.app2.plist",
        ].sorted())
        #expect(paths(report.apps.first { $0.name == "Notes" }, context) == ["/Applications/Notes.app", "~/Library/Application Support/Notes"])
        #expect(paths(report.apps.first { $0.name == "Notesnook" }, context) == ["/Applications/Notesnook.app", "~/Library/Application Support/Notesnook"])
        let claimed = Set(report.apps.flatMap(\.parts).flatMap(\.paths).map { context.env.display($0) })
        #expect(!claimed.contains("~/Library/Caches/com.foo.app.helper"))
        #expect(!claimed.contains("~/Library/Preferences/com.foo.app.helper.plist"))
        #expect(!claimed.contains("~/Documents/Foolish"))
    }

    @Test func theUsersOwnFilesAreListedButNeverTicked() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Foo", id: "com.foo.app")
        try f.file("Library/Caches/com.foo.app/c")
        try f.file("Movies/Foo Library.foolib/clip", bytes: 20_000)
        try f.file("Music/Foo/song", bytes: 20_000)

        let report = await scan(f.context())
        let foo = try #require(report.apps.first)
        let own = foo.parts.filter(\.isYourFiles)
        #expect(own.map(\.title).sorted() == ["Foo", "Foo Library"])
        #expect(own.map(\.evidence).sorted() == ["~/Movies", "~/Music"])
        #expect(own.allSatisfy { !$0.selected && $0.holdsData })
        #expect(foo.parts.filter { !$0.isYourFiles }.allSatisfy { $0.selected })
        // What an uninstall takes when nothing is changed leaves the user's files out.
        #expect(foo.defaultRemovalBytes == foo.totalBytes - own.reduce(0) { $0 + $1.bytes })
    }

    @Test func protectedLibrariesAndExcludedFoldersAreKept() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Snaps", id: "com.example.snaps")
        try f.file("Pictures/Snaps Library.photoslibrary/database")
        try f.file("Library/Caches/com.example.snaps/c")
        try f.file("Library/Application Support/com.example.snaps/db")
        let context = f.context()
        context.settings.update { $0.exclusions = ["~/Library/Application Support/com.example.snaps"] }

        let report = await scan(context)
        let app = try #require(report.apps.first)
        let library = try #require(app.parts.first { $0.isYourFiles })
        #expect(library.blocked != nil)
        #expect(!library.selected)
        let support = try #require(app.parts.first { $0.kind == .support })
        #expect(support.blocked == "Excluded in Settings")
        #expect(!support.selected)
        #expect(app.parts.first { $0.kind == .caches }?.blocked == nil)
        #expect(app.defaultRemovalBytes == app.parts.filter { $0.kind == .bundle || $0.kind == .caches }.reduce(0) { $0 + $1.bytes })
    }

    @Test func dataOfTheUserInsideAnAppsFolderIsFoundAndNotTicked() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        for name in ["Paper", "Base", "Machines", "Plain"] { try f.app(name, id: "com.example.\(name.lowercased())") }
        // Documents the app keeps in its container, a database, and a virtual machine.
        try f.file("Library/Containers/com.example.paper/Data/Documents/novel.txt")
        try f.file("Library/Application Support/Base/var-17/PG_VERSION")
        try f.file("Library/Containers/com.example.machines/Data/Library/disk.qcow2")
        // Only the app's own files: a hidden file in Documents is one of them.
        try f.file("Library/Containers/com.example.plain/Data/Documents/.state/index")
        try f.file("Library/Containers/com.example.plain/Data/Library/settings")

        let report = await scan(f.context())
        func data(_ name: String) throws -> AppPart {
            try #require(report.apps.first { $0.name == name }?.parts.first { $0.kind == .container || $0.kind == .support })
        }
        for name in ["Paper", "Base"] {
            let part = try data(name)
            #expect(part.holdsData)
            #expect(!part.selected)
            #expect(part.blocked == nil)
        }
        let machine = try data("Machines")
        #expect(machine.blocked != nil)
        #expect(!machine.selected)
        let plain = try data("Plain")
        #expect(!plain.holdsData)
        #expect(plain.selected)
    }

    @Test func aFileMacOSKeepsInAContainerIsNoSignOfUse() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Boxed", id: "com.example.boxed")
        try f.file("Library/Containers/com.example.boxed/Data/file")
        try f.age("Library/Containers/com.example.boxed", days: 300)
        try f.file("Library/Containers/com.example.boxed/.com.apple.containermanagerd.metadata.plist")

        let old = Date().addingTimeInterval(-400 * 86_400)
        let report = await scan(f.context(), ApplicationsProbes(dateAdded: { _ in old }))
        let app = try #require(report.apps.first)
        #expect(app.isUnused)
        #expect(try #require(app.lastOpened) < Date().addingTimeInterval(-290 * 86_400))
    }

    @Test func aLinkIsNeverTakenForAnAppsFolder() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Linky", id: "com.example.linky")
        let precious = try f.file("Documents/Precious/thesis").deletingLastPathComponent()
        try FileManager.default.createDirectory(at: f.home.appendingPathComponent("Library/Application Support"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: f.home.appendingPathComponent("Library/Application Support/com.example.linky"), withDestinationURL: precious)

        let report = await scan(f.context())
        let app = try #require(report.apps.first)
        #expect(app.parts.map(\.kind) == [.bundle])
    }

    @Test func twoCopiesOfAnAppKeepTheirSharedData() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Foo", id: "com.foo.app")
        try f.app("Foo", id: "com.foo.app", folder: "home/Applications")
        try f.file("Library/Caches/com.foo.app/c")

        let report = await scan(f.context())
        #expect(report.apps.count == 2)
        for app in report.apps {
            #expect(app.hasOtherCopy)
            let caches = try #require(app.parts.first { $0.kind == .caches })
            #expect(caches.blocked != nil)
            #expect(!caches.selected)
            // Only the copy itself would go.
            #expect(app.defaultRemovalBytes == app.bundleBytes)
        }
    }

    @Test func filesInTheSystemLibraryNeedTheHelper() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Foo", id: "com.foo.app")
        try f.systemFile("Library/Application Support/com.foo.app/shared")
        try f.systemFile("Library/Application Support/com.foo.app2/shared")
        try f.systemFile("Library/PrivilegedHelperTools/com.foo.app.helper")
        try f.write(plist: ["Label": "com.foo.app.daemon"], to: try f.systemFile("Library/LaunchDaemons/com.foo.app.daemon.plist"))

        // Without the helper they are not offered at all.
        let without = await scan(f.context())
        #expect(without.helperInstalled == false)
        #expect(without.apps.first?.parts.contains { $0.kind == .system } == false)

        let context = f.context(helper: RecordingHelper())
        let with = await scan(context)
        #expect(with.helperInstalled)
        let system = try #require(with.apps.first?.parts.first { $0.kind == .system })
        #expect(system.paths.map { context.env.display($0) }.sorted() == [
            "/Library/Application Support/com.foo.app",
            "/Library/LaunchDaemons/com.foo.app.daemon.plist",
            "/Library/PrivilegedHelperTools/com.foo.app.helper",
        ])
        // They are deleted by root, not moved to the Trash, so the user ticks them.
        #expect(!system.selected)
        #expect(system.needsHelper)
    }

    @Test func anAppInAFolderOfItsOwnKeepsWhatItShares() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        // A suite's folder is not listed, but its copy of the app uses the same data.
        try f.app("Foo", id: "com.foo.app")
        try f.app("Foo", id: "com.foo.app", folder: "Applications/Suite")
        try f.file("Library/Caches/com.foo.app/c")
        // The vendor of a suite deeper down is in use, and so is a preference pane's ID.
        try f.app("Draw", id: "com.suite.draw", folder: "Applications/Suite/More")
        try f.app("Pane", id: "com.pane.settings", folder: "home/Library/PreferencePanes")
        for id in ["com.suite.old", "com.pane.settings"] {
            try f.file("Library/Caches/\(id)/c", bytes: 2_000_000)
            try f.file("Library/Preferences/\(id).plist")
            try f.age("Library/Caches/\(id)", days: 60)
            try f.age("Library/Preferences/\(id).plist", days: 60)
        }

        let report = await scan(f.context())
        #expect(report.apps.map(\.name) == ["Foo"])
        let foo = try #require(report.apps.first)
        #expect(foo.hasOtherCopy)
        #expect(foo.parts.first { $0.kind == .caches }?.blocked == "Also used by Foo.app in Suite")
        #expect(report.leftovers.isEmpty)
    }

    @Test func browserEditionsThatShareAProfileKeepIt() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Firefox", id: "org.mozilla.firefox")
        try f.app("Firefox Nightly", id: "org.mozilla.nightly")
        try f.app("Brand New Browser", id: "com.example.browser")
        try f.file("Library/Application Support/Firefox/Profiles/a/places.sqlite")
        try f.file("Library/Application Support/Brand New Browser/Default/Login Data")
        let report = await scan(f.context())
        for name in ["Firefox", "Firefox Nightly"] {
            let profile = report.apps.first { $0.name == name }?.parts.first { $0.kind == .profile }
            #expect(profile?.blocked != nil)
        }
        // A browser Sauber does not know is told by its password file.
        let other = report.apps.first { $0.name == "Brand New Browser" }?.parts.first { $0.kind == .support }
        #expect(other?.holdsData == true)
        #expect(other?.selected == false)
    }

    @Test func anExcludedAppIsNeverOffered() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Foo", id: "com.foo.app")
        try f.file("Library/Application Support/Foo/precious/file")
        let context = f.context()
        context.settings.update { $0.exclusions = ["/Applications/Foo.app"] }
        let foo = try #require(await scan(context).apps.first)
        #expect(foo.protection == "Excluded in Settings")
        #expect(!foo.isRemovable)

        // An exclusion inside a folder keeps the whole folder.
        context.settings.update { $0.exclusions = ["~/Library/Application Support/Foo/precious"] }
        let support = try #require(await scan(context).apps.first?.parts.first { $0.kind == .support })
        #expect(support.blocked == "Excluded in Settings")
    }

    @Test func theUsersScriptsAreNotTicked() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Foo", id: "com.foo.app")
        try f.file("Library/Application Scripts/com.foo.app/mine.scpt")
        let scripts = try #require(await scan(f.context()).apps.first?.parts.first { $0.kind == .scripts })
        #expect(scripts.holdsData)
        #expect(!scripts.selected)
    }

    // MARK: - Unused, running, protected

    @Test func unusedMeansNotOpenedForSixMonths() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        for name in ["Old", "Never", "Fresh", "Recent", "NoDates", "Busy"] {
            try f.app(name, id: "com.example." + name.lowercased())
        }
        let now = Date()
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
        let opened: [String: Date] = ["Old.app": ago(220), "Recent.app": ago(10), "Busy.app": ago(400)]
        let added: [String: Date] = ["Old.app": ago(500), "Never.app": ago(300), "Fresh.app": ago(5), "Recent.app": ago(400), "Busy.app": ago(500)]
        let probes = ApplicationsProbes(
            lastUsed: { opened[$0.lastPathComponent] }, dateAdded: { added[$0.lastPathComponent] })

        let report = await scan(f.context(running: ["com.example.busy"]), probes)
        #expect(report.unusedApps.map(\.name).sorted() == ["Never", "Old"])
        let busy = try #require(report.apps.first { $0.name == "Busy" })
        #expect(busy.isRunning)
        #expect(!busy.isRemovable)
        #expect(!busy.isUnused)
        #expect(report.apps.first { $0.name == "Never" }?.lastOpened == nil)
        #expect(report.headline == "2 not opened in 6 months")
        #expect(report.attention == nil)
        let unusedBytes = report.unusedApps.reduce(0) { $0 + $1.defaultRemovalBytes }
        #expect(report.totals.reviewBytes == unusedBytes)
        #expect(report.totals.safeBytes == 0)
    }

    @Test func anAppThatWritesItsOwnDataOrIsOpenIsInUse() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        // Spotlight never notes an app that starts at login. Its own data shows it runs.
        try f.app("Menu", id: "com.example.menu")
        try f.file("Library/Preferences/com.example.menu.plist")
        // Really unused: nothing of it has changed for most of a year.
        try f.app("Stale", id: "com.example.stale")
        try f.file("Library/Caches/com.example.stale/cache")
        try f.age("Library/Caches/com.example.stale", days: 300)
        // The user's own documents changing says nothing about the app being used.
        try f.app("Album", id: "com.example.album")
        try f.file("Pictures/Album/photo")
        try f.app("Open", id: "com.example.open")
        let old = Date().addingTimeInterval(-400 * 86_400)
        let probes = ApplicationsProbes(dateAdded: { _ in old })

        let report = await scan(f.context(running: ["com.example.open"]), probes)
        let menu = try #require(report.apps.first { $0.name == "Menu" })
        #expect(!menu.isUnused)
        #expect(try #require(menu.lastOpened) > Date().addingTimeInterval(-3600))
        let stale = try #require(report.apps.first { $0.name == "Stale" })
        #expect(stale.isUnused)
        #expect(try #require(stale.lastOpened) < Date().addingTimeInterval(-290 * 86_400))
        let album = try #require(report.apps.first { $0.name == "Album" })
        #expect(album.isUnused)
        #expect(album.lastOpened == nil)
        let open = try #require(report.apps.first { $0.name == "Open" })
        #expect(!open.isUnused)
        #expect(open.lastOpened != nil)
        #expect(report.unusedApps.map(\.name).sorted() == ["Album", "Stale"])
    }

    @Test func systemAppsAndSauberItselfAreNeverOffered() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Terminal", id: "com.apple.Terminal")
        try f.app("iMovie", id: "com.apple.iMovieApp", store: true)
        try f.app("Sauber", id: AppInfo.bundleID)
        try f.app("Other", id: "com.example.other")
        let old = Date().addingTimeInterval(-400 * 86_400)
        let probes = ApplicationsProbes(lastUsed: { _ in old }, dateAdded: { _ in old })

        let report = await scan(f.context(), probes)
        let terminal = try #require(report.apps.first { $0.name == "Terminal" })
        #expect(terminal.protection == "An Apple app from outside the App Store")
        #expect(!terminal.isRemovable)
        #expect(!terminal.isUnused)
        let own = try #require(report.apps.first { $0.name == "Sauber" })
        #expect(own.protection == "This is Sauber")
        #expect(!own.isUnused)
        // An Apple app the App Store installed comes and goes like any other.
        let iMovie = try #require(report.apps.first { $0.name == "iMovie" })
        #expect(iMovie.protection == nil)
        #expect(iMovie.vendor == "Apple")
        #expect(iMovie.isUnused)
        #expect(report.unusedApps.map(\.name).sorted() == ["Other", "iMovie"])
    }

    // MARK: - The demo

    @Test func theDemoIsTheMockup() {
        let r = ApplicationsReport.demo()
        #expect(r.apps.count == 64)
        #expect(r.totals.items == 64)
        #expect(ByteFormat.string(r.totals.foundBytes) == "96.2 GB")
        #expect(ByteFormat.string(r.totals.reviewBytes) == "6.2 GB")
        #expect(r.totals.safeBytes == 0)
        #expect(r.headline == "6 updates · 2 not opened in 6 months")
        #expect(r.attention == Attention("6 updates", tone: .neutral))
        #expect(r.unusedApps.map(\.name) == ["iMovie", "GarageBand"])
        #expect(r.updates.count == 6)
        #expect(r.leftovers.count == 5)
        #expect(r.apps.prefix(9).map(\.name) == [
            "Xcode", "iMovie", "Google Chrome", "ChatGPT", "GarageBand", "Blender", "WhatsApp", "Keynote", "Stats",
        ])
        #expect(r.apps.prefix(9).map(\.letters) == ["Xc", "iM", "Ch", "Cg", "Gb", "Bl", "Wa", "Ke", "St"])
        #expect(r.apps.prefix(9).map(\.tone) == [0, 1, 2, 3, 0, 1, 2, 3, 0])
        #expect(r.apps.prefix(9).map { ByteFormat.gigabytes($0.totalBytes) } == ["70.3", "6.4", "3.3", "2.1", "1.9", "1.6", "1.2", "0.9", "0.1"])
        #expect(r.apps.prefix(9).map { "\($0.version) · \($0.vendor)" } == [
            "27.2 · Apple", "10.5 · Apple", "143.0 · Google", "1.2026.340 · OpenAI", "10.5 · Apple",
            "5.0 · Blender Foundation", "26.48 · WhatsApp", "15.1 · Apple", "3.1 · Serhiy Mytrovtsiy",
        ])

        let iMovie = r.apps[1]
        #expect(iMovie.source == .appStore)
        #expect(iMovie.parts.map(\.title) == ["iMovie.app", "App data", "Caches", "Preferences", "iMovie Library"])
        #expect(iMovie.parts.map(\.evidence) == [
            "/Applications", "~/Library/Containers/com.apple.iMovieApp", "~/Library/Caches/com.apple.iMovieApp",
            "~/Library/Preferences", "~/Movies",
        ])
        #expect(iMovie.parts.map { ByteFormat.string($0.bytes) } == ["3.8 GB", "412 MB", "96 MB", "24 KB", "2.1 GB"])
        #expect(iMovie.parts.map(\.selected) == [true, true, true, true, false])
        #expect(iMovie.parts.last?.isYourFiles == true)
        // The two unused apps, as ticked in the mockup: 6.2 GB.
        #expect(ByteFormat.string(r.unusedApps.reduce(0) { $0 + $1.defaultRemovalBytes }) == "6.2 GB")
        // The list is in the order it claims.
        #expect(r.apps.map(\.totalBytes) == r.apps.map(\.totalBytes).sorted(by: >))
    }

    @Test func theDemoNeverReadsTheDiskOrTheNetwork() async {
        let asked = Recorder<URL>()
        let probes = ApplicationsProbes(
            lastUsed: { _ in Issue.record("Spotlight was asked in the demo"); return nil },
            fetch: { url in
                await asked.add(url)
                return Data()
            },
            brewOutdated: {
                await asked.add(URL(fileURLWithPath: "/brew"))
                return nil
            })
        let report = await ApplicationsScanner(context: .demo(), probes: probes).scan()
        #expect(report.apps.count == 64)
        #expect(await asked.values.isEmpty)
    }

    @Test func aFixtureScanUsesNoNetwork() throws {
        let f = try AppsFixture()
        defer { f.remove() }
        let probes = ApplicationsProbes.standard(for: f.context().env)
        #expect(probes.fetch == nil)
        #expect(probes.brewOutdated == nil)
        #expect(ApplicationsProbes.standard(for: AppContext.demo().env).fetch == nil)
    }

    @Test func removingAppsAndPartsKeepsTheTotalsRight() {
        let demo = ApplicationsReport.demo()
        let iMovie = demo.apps[1]
        let without = demo.removingApps([iMovie.id])
        #expect(without.apps.count == 63)
        #expect(without.totals.foundBytes == demo.totals.foundBytes - iMovie.totalBytes)
        #expect(without.headline == "6 updates · 1 not opened in 6 months")

        let reset = demo.removingParts(["container", "caches", "preferences"], of: iMovie.id)
        let after = reset.app(iMovie.id)
        #expect(after?.parts.map(\.title) == ["iMovie.app", "iMovie Library"])
        #expect(reset.totals.foundBytes == demo.totals.foundBytes - 412_000_000 - 96_000_000 - 24_000)
        #expect(demo.removingLeftovers(["com.spotify.client"]).leftovers.count == 4)
    }
}
