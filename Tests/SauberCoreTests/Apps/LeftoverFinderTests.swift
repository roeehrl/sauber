import Foundation
import Testing
@testable import SauberCore

@Suite struct LeftoverFinderTests {
    @Test func onlyRegisteredDomainsWithThreePartsAreBundleIDs() {
        #expect(LeftoverFinder.isReverseDNS("com.gone.app"))
        #expect(LeftoverFinder.isReverseDNS("io.github.someone.tool"))
        #expect(LeftoverFinder.isReverseDNS("org.videolan.vlc"))
        #expect(!LeftoverFinder.isReverseDNS("Google"))
        #expect(!LeftoverFinder.isReverseDNS("default.store"))
        #expect(!LeftoverFinder.isReverseDNS("com.vendor"))
        #expect(!LeftoverFinder.isReverseDNS("python3.11.cache"))
        #expect(!LeftoverFinder.isReverseDNS("Foo.Bar.Baz"))
        #expect(!LeftoverFinder.isReverseDNS("com..app"))
        #expect(!LeftoverFinder.isReverseDNS("com.some app.thing"))
    }

    @Test func relatedIDsAndVendors() {
        #expect(LeftoverFinder.related("com.foo.app", "com.foo.app"))
        #expect(LeftoverFinder.related("com.foo.app", "com.foo.app.helper"))
        #expect(LeftoverFinder.related("com.foo.app.helper", "com.foo.app"))
        #expect(!LeftoverFinder.related("com.foo.app", "com.foo.app2"))
        #expect(LeftoverFinder.vendorKey("com.google.Chrome") == "com.google")
        #expect(LeftoverFinder.vendorKey("com.google.Keystone.Agent") == "com.google")
        #expect(LeftoverFinder.vendorKey("io.github.someone.tool") == "io.github.someone")
        #expect(LeftoverFinder.vendorKey("io.github.other.tool") != LeftoverFinder.vendorKey("io.github.someone.tool"))
        #expect(LeftoverFinder.isApple("com.apple.Safari"))
        #expect(!LeftoverFinder.isApple("com.applesauce.app"))
        #expect(LeftoverFinder.candidateIDs("com.foo.app.helper") == ["com.foo.app.helper", "com.foo.app"])
        #expect(LeftoverFinder.readableName("org.mozilla.firefox") == "Firefox")
        #expect(LeftoverFinder.readableName("com.spotify.client") == "Spotify")
    }

    @Test func listsWhatAnUninstalledAppLeftAndLeavesEverythingElse() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Foo", id: "com.foo.app")

        // Left by an app that is gone: five places, all quiet for two months.
        let gone = [
            "Library/Application Support/com.gone.app", "Library/Caches/com.gone.app", "Library/Containers/com.gone.app",
            "Library/Preferences/com.gone.app.plist", "Library/Saved Application State/com.gone.app.savedState",
        ]
        try f.file("Library/Application Support/com.gone.app/database", bytes: 2_000_000)
        try f.file("Library/Caches/com.gone.app/cache")
        try f.file("Library/Containers/com.gone.app/Data/file")
        try f.file("Library/Preferences/com.gone.app.plist")
        try f.file("Library/Saved Application State/com.gone.app.savedState/windows")

        // Everything below must be left alone.
        let kept = [
            "Library/Caches/com.apple.something",        // Apple's
            "Library/Caches/com.foo.app",                // its app is installed
            "Library/Caches/com.foo.app.helper",         // part of an installed app
            "Library/Caches/com.foo.other",              // same vendor as an installed app
            "Library/Caches/com.run.app",                // its app is open
            "Library/Caches/com.run.sibling",            // same vendor as an open app
            "Library/Caches/com.agent.tool",             // a launch agent starts it
            "Library/Caches/com.known.app",              // macOS knows the app, somewhere else
            "Library/Application Support/Google",        // a shared vendor folder
            "Library/Application Support/default.store", // not a bundle ID
            "Library/Caches/com.fresh.app",              // changed just now
            "Library/Caches/org.tool.cache",             // a tool's cache: nothing says it was an app
            "Library/Caches/com.tiny.app",               // an app's, but too small to be worth a row
        ]
        for folder in kept { try f.file(folder + "/data", bytes: 2_000_000) }
        try f.file("Library/Caches/com.tiny.app/data", bytes: 100)
        // Each of these was an app once, as far as a preference file can tell.
        for id in ["com.fresh.app", "com.tiny.app", "com.known.app", "com.agent.tool", "com.run.app", "com.run.sibling", "com.foo.other"] {
            try f.file("Library/Preferences/\(id).plist")
            try f.age("Library/Preferences/\(id).plist", days: 60)
        }
        try f.plist("Library/LaunchAgents/com.agent.tool.plist", ["Label": "com.agent.tool"])
        // A link named like a bundle ID is never followed.
        let target = try f.file("Documents/Thesis/chapter").deletingLastPathComponent()
        try FileManager.default.createSymbolicLink(
            at: f.home.appendingPathComponent("Library/Caches/com.link.app"), withDestinationURL: target)

        for path in gone + kept where path != "Library/Caches/com.fresh.app" {
            try f.age(path, days: 60)
        }

        let context = f.context(running: ["com.run.app"])
        let probes = ApplicationsProbes(isRegistered: { $0.lowercased() == "com.known.app" })
        let report = await ApplicationsScanner(context: context, probes: probes).scan()

        #expect(report.leftovers.map(\.id) == ["com.gone.app"])
        let leftover = try #require(report.leftovers.first)
        #expect(leftover.places.map(\.evidence).sorted() == gone.map { "~/" + $0 }.sorted())
        #expect(leftover.places.first?.evidence == "~/Library/Application Support/com.gone.app")
        #expect(Set(leftover.places.map(\.title)) == ["App data", "Caches", "Preferences", "Saved state"])
        #expect(leftover.bytes == leftover.places.reduce(0) { $0 + $1.bytes })
        #expect(leftover.name == "Gone")
        let changed = try #require(leftover.lastChanged)
        #expect(changed < Date().addingTimeInterval(-50 * 86_400))
        // Leftovers are not part of what the apps use.
        #expect(report.totals.foundBytes == report.apps.reduce(0) { $0 + $1.totalBytes })
    }

    @Test func aFolderThatChangedLatelyIsInUse() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.file("Library/Caches/com.gone.app/cache", bytes: 2_000_000)
        try f.file("Library/Application Support/com.gone.app/database")
        try f.file("Library/Preferences/com.gone.app.plist")
        for path in ["Library/Caches/com.gone.app", "Library/Application Support/com.gone.app", "Library/Preferences/com.gone.app.plist"] {
            try f.age(path, days: 60)
        }
        let context = f.context()
        let finder = LeftoverFinder(env: context.env, index: LibraryIndex(env: context.env))
        #expect(finder.find(installed: [], running: []).map(\.id) == ["com.gone.app"])

        // One recent change anywhere in it, and the whole thing is left alone.
        try f.file("Library/Application Support/com.gone.app/journal")
        let again = LeftoverFinder(env: context.env, index: LibraryIndex(env: context.env))
        #expect(again.find(installed: [], running: []).isEmpty)
    }

    @Test func protectedAndExcludedPlacesAreNeverListed() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        for id in ["com.gone.app", "com.other.app"] {
            try f.file("Library/Caches/\(id)/cache")
            try f.file("Library/Saved Application State/\(id).savedState/windows")
            try f.age("Library/Caches/\(id)", days: 60)
            try f.age("Library/Saved Application State/\(id).savedState", days: 60)
        }
        let context = f.context()
        let finder = LeftoverFinder(
            env: context.env, index: LibraryIndex(env: context.env),
            exclusions: ["~/Library/Caches/com.other.app", "~/Library/Saved Application State/com.other.app.savedState"],
            minimumBytes: 0)
        #expect(finder.find(installed: [], running: []).map(\.id) == ["com.gone.app"])
    }

    @Test func aToolsCacheIsNotAnAppsLeftover() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        // Like the Swift package cache: a bundle ID for a name, in use by no app, and no
        // preference file, saved state or container to say an app ever had that ID.
        try f.file("Library/Caches/org.tool.packages/repositories", bytes: 3_000_000)
        try f.file("Library/Application Support/org.tool.packages/state", bytes: 3_000_000)
        try f.age("Library/Caches/org.tool.packages", days: 200)
        try f.age("Library/Application Support/org.tool.packages", days: 200)
        let context = f.context()
        let finder = LeftoverFinder(env: context.env, index: LibraryIndex(env: context.env))
        #expect(finder.find(installed: [], running: []).isEmpty)

        // The same folders with a preference file beside them were an app's.
        try f.file("Library/Preferences/org.tool.packages.plist")
        try f.age("Library/Preferences/org.tool.packages.plist", days: 200)
        let again = LeftoverFinder(env: context.env, index: LibraryIndex(env: context.env))
        #expect(again.find(installed: [], running: []).map(\.id) == ["org.tool.packages"])
    }

    @Test func smallLeftoversAreNotWorthARow() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.file("Library/Preferences/com.gone.app.plist")
        try f.age("Library/Preferences/com.gone.app.plist", days: 60)
        let context = f.context()
        let index = LibraryIndex(env: context.env)
        #expect(LeftoverFinder(env: context.env, index: index).find(installed: [], running: []).isEmpty)
        #expect(LeftoverFinder(env: context.env, index: index, minimumBytes: 0).find(installed: [], running: []).count == 1)
    }
}
