import Foundation
import Testing
@testable import SauberCore

/// The update check, fed from fixtures. Nothing here touches the network.
@Suite struct AppUpdateCheckerTests {
    static let appcast = Data("""
    <?xml version="1.0" encoding="utf-8"?>
    <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
      <channel>
        <title>Foo</title>
        <item>
          <title>3.0 beta</title>
          <sparkle:version>300</sparkle:version>
          <sparkle:shortVersionString>3.0b1</sparkle:shortVersionString>
          <sparkle:channel>beta</sparkle:channel>
        </item>
        <item>
          <title>2.5</title>
          <sparkle:version>250</sparkle:version>
          <sparkle:shortVersionString>2.5</sparkle:shortVersionString>
          <sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>
        </item>
        <item>
          <title>2.1</title>
          <enclosure url="https://example.com/foo-2.1.zip" sparkle:version="210" sparkle:shortVersionString="2.1" length="1" type="application/octet-stream"/>
        </item>
        <item>
          <title>2.0</title>
          <sparkle:version>200</sparkle:version>
          <sparkle:shortVersionString>2.0</sparkle:shortVersionString>
          <sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
        </item>
      </channel>
    </rss>
    """.utf8)

    static let store = Data("""
    {"resultCount": 3, "results": [
      {"kind": "mac-software", "bundleId": "com.store.newer", "version": "1.2", "trackId": 111, "artistName": "Newer Inc."},
      {"kind": "mac-software", "bundleId": "com.store.same", "version": "2.0", "trackId": 222, "artistName": "Same GmbH"},
      {"kind": "software", "bundleId": "com.store.phone", "version": "9.0", "trackId": 333}
    ]}
    """.utf8)

    /// Stands in for the network: one feed that works, one that is down, one that is not
    /// a feed, and the App Store.
    static let fetch: @Sendable (URL) async throws -> Data = { url in
        switch url.host {
        case "feed.example.com": return appcast
        case "junk.example.com": return Data("<html><body>Not found</body></html>".utf8)
        case "itunes.apple.com": return store
        default: throw URLError(.timedOut)
        }
    }

    private func subject(_ name: String, id: String? = nil, version: String = "1.0", build: String = "1", feed: String? = nil, store: Bool = false) -> AppUpdateChecker.Subject {
        AppUpdateChecker.Subject(
            appID: "/Applications/\(name).app", name: name, bundleID: id ?? "com.example.\(name.lowercased())",
            version: version, build: build, url: URL(fileURLWithPath: "/Applications/\(name).app"),
            feedURL: feed.flatMap(URL.init(string:)), hasStoreReceipt: store)
    }

    // MARK: - Versions

    @Test func versionsCompareAsSparkleComparesThem() {
        #expect(VersionCompare.isNewer("1.10", than: "1.9"))
        #expect(!VersionCompare.isNewer("1.9", than: "1.10"))
        #expect(VersionCompare.compare("2.0", "2.0") == .orderedSame)
        #expect(VersionCompare.compare("2.0", "2.0.0") == .orderedSame)
        #expect(VersionCompare.isNewer("2.0.1", than: "2.0"))
        #expect(VersionCompare.isNewer("2.0", than: "2.0b1"))
        #expect(!VersionCompare.isNewer("2.0b1", than: "2.0"))
        #expect(VersionCompare.isNewer("2.0b2", than: "2.0b1"))
        #expect(VersionCompare.isNewer("143.0.7499.170", than: "143.0.7499.41"))
        #expect(VersionCompare.isNewer("861", than: "860"))
        #expect(VersionCompare.isNewer("1.2026.340", than: "1.2026.34"))
        #expect(VersionCompare.isNewer("18446744073709551617", than: "18446744073709551616"))
        #expect(!VersionCompare.isNewer("1.0", than: "1.0"))
    }

    // MARK: - Sparkle

    @Test func aFeedOffersTheNewestReleaseThisMacCanRun() throws {
        let items = try #require(Appcast.items(Self.appcast))
        #expect(items.map(\.version) == ["300", "250", "210", "200"])
        // Not the beta, and not the one that needs a newer macOS.
        let latest = try #require(Appcast.latest(items, system: "27.0"))
        #expect(latest.version == "210")
        #expect(latest.shortVersion == "2.1")
        // A far newer macOS may have 2.5. An older one is not offered 2.0, which asks for 12.
        #expect(Appcast.latest(items, system: "100.0")?.version == "250")
        #expect(Appcast.latest(items, system: "11.0")?.version == "210")
        #expect(Appcast.items(Data("nonsense".utf8)) == nil)
        #expect(Appcast.items(Data("<html><body>Not found</body></html>".utf8)) == nil)
    }

    @Test func sparkleAppsAreComparedByBuild() async {
        let checker = AppUpdateChecker(fetch: Self.fetch, systemVersion: "27.0")
        let older = subject("Older", version: "1.5", build: "150", feed: "https://feed.example.com/appcast.xml")
        let current = subject("Current", version: "2.1", build: "210", feed: "https://feed.example.com/appcast.xml")
        let result = await checker.check([older, current])

        let update = result.states[older.appID]?.update
        #expect(update?.availableVersion == "2.1")
        #expect(update?.installedVersion == "1.5")
        #expect(update?.channel == .sparkle)
        // "Update" opens the app, whose own updater does the rest.
        #expect(update?.action == .openApp(older.url))
        #expect(result.states[current.appID] == .upToDate)
    }

    @Test func aFailedCheckIsUnknownNeverUpToDate() async {
        let checker = AppUpdateChecker(fetch: Self.fetch, systemVersion: "27.0")
        let down = subject("Down", feed: "https://down.example.com/appcast.xml")
        let junk = subject("Junk", feed: "https://junk.example.com/appcast.xml")
        let none = subject("None")
        let result = await checker.check([down, junk, none])

        #expect(result.states[down.appID]?.isUnknown == true)
        #expect(result.states[junk.appID]?.isUnknown == true)
        #expect(result.states[down.appID] != .upToDate)
        // An app with nothing to ask is simply not checked.
        #expect(result.states[none.appID] == .notChecked)
    }

    // MARK: - App Store

    @Test func storeAppsAreLookedUpByBundleID() async throws {
        let asked = Recorder<URL>()
        let checker = AppUpdateChecker(
            fetch: { url in
                await asked.add(url)
                return try await Self.fetch(url)
            }, country: "de", systemVersion: "27.0")
        let newer = subject("Newer", id: "com.store.newer", version: "1.0", store: true)
        let same = subject("Same", id: "com.store.same", version: "2.0", store: true)
        let missing = subject("Missing", id: "com.store.missing", version: "1.0", store: true)
        let phone = subject("Phone", id: "com.store.phone", version: "1.0", store: true)
        let result = await checker.check([newer, same, missing, phone])
        // One app for every device, at the same version here: that is the newest there is.
        let level = subject("Level", id: "com.store.phone", version: "9.0", store: true)
        #expect(await AppUpdateChecker(fetch: Self.fetch).check([level]).states[level.appID] == .upToDate)

        let update = try #require(result.states[newer.appID]?.update)
        #expect(update.availableVersion == "1.2")
        #expect(update.channel == .appStore)
        #expect(update.action == .appStore(URL(string: "macappstore://apps.apple.com/app/id111")!))
        #expect(result.states[same.appID] == .upToDate)
        // Not in the store's answer, or only as an iPhone app: unknown, not up to date.
        #expect(result.states[missing.appID]?.isUnknown == true)
        #expect(result.states[phone.appID]?.isUnknown == true)
        #expect(result.sellers[newer.appID] == "Newer Inc.")

        // One request for all four, to the store, for the right country.
        let urls = await asked.values
        #expect(urls.count == 1)
        let query = URLComponents(url: try #require(urls.first), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(urls.first?.host == "itunes.apple.com")
        #expect(query.first { $0.name == "bundleId" }?.value == "com.store.newer,com.store.same,com.store.missing,com.store.phone")
        #expect(query.first { $0.name == "country" }?.value == "de")
    }

    @Test func withoutANetworkNothingIsAskedAndNothingIsClaimed() async {
        let checker = AppUpdateChecker(fetch: nil)
        let feed = subject("Feed", feed: "https://feed.example.com/appcast.xml")
        let shop = subject("Shop", store: true)
        let result = await checker.check([feed, shop])
        #expect(result.states[feed.appID] == .notChecked)
        #expect(result.states[shop.appID] == .notChecked)
    }

    @Test func whenTheStoreIsDownEveryStoreAppIsUnknown() async {
        let checker = AppUpdateChecker(fetch: { _ in throw URLError(.notConnectedToInternet) })
        let a = subject("A", store: true), b = subject("B", store: true)
        let result = await checker.check([a, b])
        #expect(result.states[a.appID]?.isUnknown == true)
        #expect(result.states[b.appID]?.isUnknown == true)
    }

    // MARK: - Homebrew

    @Test func casksAreReadFromHomebrewsReceipts() throws {
        let f = try AppsFixture()
        defer { f.remove() }
        let room = "opt/homebrew/Caskroom"
        try f.systemFile("\(room)/foo-app/.metadata/INSTALL_RECEIPT.json")
        try Data(#"{"uninstall_artifacts": [{"app": ["Foo.app"]}, {"zap": [{"trash": ["~/Library/Caches/Foo"]}]}]}"#.utf8)
            .write(to: f.base.appendingPathComponent("\(room)/foo-app/.metadata/INSTALL_RECEIPT.json"))
        try f.systemFile("\(room)/renamed/.metadata/INSTALL_RECEIPT.json")
        try Data(#"{"uninstall_artifacts": [{"app": ["Original.app", {"target": "/Applications/Renamed.app"}]}]}"#.utf8)
            .write(to: f.base.appendingPathComponent("\(room)/renamed/.metadata/INSTALL_RECEIPT.json"))
        // A cask from before receipts: the app sits in the version folder.
        try f.systemFile("\(room)/bar-app/1.0/Bar.app/Contents/Info.plist")
        // A cask that ran an installer: its receipt names IDs instead of an app.
        try f.systemFile("\(room)/windows-app/.metadata/INSTALL_RECEIPT.json")
        try Data(#"{"uninstall_artifacts": [{"uninstall": [{"pkgutil": "com.vendor.remote", "quit": ["com.vendor.helper"]}]}]}"#.utf8)
            .write(to: f.base.appendingPathComponent("\(room)/windows-app/.metadata/INSTALL_RECEIPT.json"))
        // A cask that installed no app is of no interest.
        try f.systemFile("\(room)/some-tools/2.0/bin/tool")

        let casks = BrewCasks.installed(f.context().env).sorted { $0.token < $1.token }
        #expect(casks == [
            BrewCask(token: "bar-app", apps: ["Bar.app"]),
            BrewCask(token: "foo-app", apps: ["Foo.app"]),
            BrewCask(token: "renamed", apps: ["Renamed.app"]),
            BrewCask(token: "windows-app", apps: [], ids: ["com.vendor.helper", "com.vendor.remote"]),
        ])
        let checker = AppUpdateChecker(fetch: nil, casks: casks)
        let remote = URL(fileURLWithPath: "/Applications/Remote.app")
        #expect(checker.cask(for: remote, bundleID: "com.vendor.remote")?.token == "windows-app")
        #expect(checker.cask(for: remote, bundleID: "com.vendor.remote2") == nil)
    }

    @Test func onlyRealCaskNamesReachACommand() {
        #expect(BrewCasks.isToken("google-chrome"))
        #expect(BrewCasks.isToken("font-sf-mono@beta"))
        #expect(!BrewCasks.isToken("foo; rm -rf ~"))
        #expect(!BrewCasks.isToken("-force"))
        #expect(!BrewCasks.isToken("Foo"))
        #expect(!BrewCasks.isToken(""))
    }

    @Test func homebrewSaysWhichCasksAreOutdated() async {
        let outdated = Data(#"{"formulae": [], "casks": [{"name": "foo-app", "installed_versions": ["1.0"], "current_version": "1.1,45"}]}"#.utf8)
        #expect(BrewCasks.outdated(outdated) == ["foo-app": BrewCasks.Outdated(current: "1.1", installed: "1.0")])
        #expect(BrewCasks.outdated(Data("Error: no".utf8)) == nil)

        let casks = [BrewCask(token: "foo-app", apps: ["Foo.app"]), BrewCask(token: "bar-app", apps: ["Bar.app"])]
        let foo = subject("Foo"), bar = subject("Bar"), other = subject("Other")
        let checker = AppUpdateChecker(fetch: nil, brewOutdated: { outdated }, casks: casks)
        let result = await checker.check([foo, bar, other])
        let update = result.states[foo.appID]?.update
        #expect(update?.availableVersion == "1.1")
        #expect(update?.channel == .homebrew)
        // Sauber shows the command. It does not run it.
        #expect(update?.action == .brew("brew upgrade --cask foo-app"))
        #expect(result.states[bar.appID] == .upToDate)
        #expect(result.states[other.appID] == .notChecked)

        // Homebrew gave no answer: unknown for its casks.
        let silent = AppUpdateChecker(fetch: nil, brewOutdated: { nil }, casks: casks)
        let nothing = await silent.check([foo, bar])
        #expect(nothing.states[foo.appID]?.isUnknown == true)
        #expect(nothing.states[bar.appID]?.isUnknown == true)
    }

    @Test func anAppThatUpdatedItselfIsNotOutdatedWhateverHomebrewRemembers() async {
        func state(_ version: String, installed: String, current: String) async -> AppUpdateState? {
            let answer = Data(#"{"casks": [{"name": "foo-app", "installed_versions": ["\#(installed)"], "current_version": "\#(current)"}]}"#.utf8)
            let checker = AppUpdateChecker(
                fetch: nil, brewOutdated: { answer }, casks: [BrewCask(token: "foo-app", apps: ["Foo.app"])])
            let foo = subject("Foo", version: version)
            return await checker.check([foo]).states[foo.appID]
        }
        #expect(await state("1.1", installed: "1.0", current: "1.1") == .upToDate)
        #expect(await state("1.2", installed: "1.0", current: "1.1") == .upToDate)
        #expect(await state("1.0", installed: "1.0", current: "1.1")?.update != nil)
        // The same version with a newer build is an update.
        #expect(await state("1.1", installed: "1.1,44", current: "1.1,45")?.update != nil)
        // A cask without version numbers: only Homebrew can tell.
        #expect(await state("1.0", installed: "latest", current: "latest")?.update != nil)
    }

    @Test func homebrewAnswersWhenTheAppsOwnFeedDoesNot() async {
        let outdated = Data(#"{"formulae": [], "casks": [{"name": "foo-app", "installed_versions": ["1.0"], "current_version": "1.1"}]}"#.utf8)
        let casks = [BrewCask(token: "foo-app", apps: ["Foo.app"])]
        let checker = AppUpdateChecker(fetch: Self.fetch, brewOutdated: { outdated }, casks: casks, systemVersion: "27.0")
        let down = subject("Foo", feed: "https://down.example.com/appcast.xml")
        let result = await checker.check([down])
        #expect(result.states[down.appID]?.update?.channel == .homebrew)

        // When the app's own feed answers, it is the one that counts.
        let fine = subject("Foo", version: "2.1", build: "210", feed: "https://feed.example.com/appcast.xml")
        let second = await checker.check([fine])
        #expect(second.states[fine.appID] == .upToDate)
    }

    // MARK: - Through the scanner

    @Test func theScannerReportsUpdatesAndFailedChecks() async throws {
        let f = try AppsFixture()
        defer { f.remove() }
        try f.app("Older", id: "com.example.older", version: "1.5", build: "150", feed: "https://feed.example.com/appcast.xml")
        try f.app("Down", id: "com.example.down", feed: "https://down.example.com/appcast.xml")
        try f.app("Plain", id: "com.example.plain")
        // A feed that is not HTTPS is not asked at all.
        try f.app("Insecure", id: "com.example.insecure", feed: "http://feed.example.com/appcast.xml")
        try f.app("Shop", id: "com.store.newer", version: "1.0", store: true)

        let report = await ApplicationsScanner(context: f.context(), probes: ApplicationsProbes(fetch: Self.fetch)).scan()
        #expect(report.updates.map(\.name).sorted() == ["Older", "Shop"])
        #expect(report.uncheckedApps.map(\.name) == ["Down"])
        #expect(report.apps.first { $0.name == "Plain" }?.update == .notChecked)
        #expect(report.apps.first { $0.name == "Insecure" }?.update == .notChecked)
        #expect(report.headline == "2 updates")
        #expect(report.attention == Attention("2 updates", tone: .neutral))
        // The store named who sells the app the store signed.
        #expect(report.apps.first { $0.name == "Shop" }?.vendor == "Newer")
    }
}
