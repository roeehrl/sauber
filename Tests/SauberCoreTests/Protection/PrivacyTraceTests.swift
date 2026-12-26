import Foundation
import Testing
@testable import SauberCore

@Suite struct PrivacyTraceTests {
    private let chrome = "~/Library/Application Support/Google/Chrome"
    private let chromeCaches = "~/Library/Caches/Google/Chrome"

    /// A Chrome folder with two profiles, as Chrome lays it out.
    private func makeChrome(_ fx: ProtectionFixture) throws {
        let create = "CREATE TABLE urls(id INTEGER PRIMARY KEY, url TEXT)"
        let insert = "INSERT INTO urls(url) VALUES(?)"
        try fx.writeHistory("\(chrome)/Default/History", create: create, insert: insert, urls: [
            "https://www.example.com/a", "https://www.example.com/b?q=1", "http://news.example.org:8080/today",
            "file:///Users/someone/report.pdf", "chrome://settings/",
        ])
        try fx.writeHistory("\(chrome)/Profile 1/History", create: create, insert: insert, urls: [
            "https://www.example.com/c", "https://shop.example.net/",
        ])
        for profile in ["Default", "Profile 1"] {
            for file in ["History-journal", "Favicons", "Visited Links", "Top Sites", "Shortcuts", "DownloadMetadata", "Network/Cookies",
                         "Bookmarks", "Login Data", "Web Data", "Preferences", "Extensions/abc/manifest.json", "Sessions/Tabs_1"] {
                try fx.write("\(chrome)/\(profile)/\(file)")
            }
            try fx.write("\(chromeCaches)/\(profile)/Cache/Cache_Data/f_0001")
            try fx.write("\(chromeCaches)/\(profile)/Code Cache/js/index")
        }
        try fx.write("\(chrome)/Local State")
        try fx.write("\(chrome)/System Profile/Preferences")
        try fx.write("\(chrome)/Guest Profile/Preferences")
    }

    private func scan(_ fx: ProtectionFixture, wifi: [String]? = nil) async -> [PrivacyTrace] {
        await PrivacyTraceScanner(env: fx.env, wifi: { wifi }).scan()
    }

    @Test func findsChromeAndCountsItsSites() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try makeChrome(fx)

        let traces = await scan(fx)
        #expect(traces.map(\.id) == ["chrome"])
        let trace = try #require(traces.first)
        #expect(trace.name == "Google Chrome")
        #expect(trace.detail == "History, cookies, download list, caches")
        // www.example.com, news.example.org, shop.example.net. Local files and internal pages are not sites.
        #expect(trace.holds == "3 sites")
        #expect((trace.bytes ?? 0) > 0)
        #expect(trace.clearable)
        #expect(trace.requiresClosedApps == ["com.google.Chrome"])
        #expect(trace.folders.map(\.lastPathComponent).sorted() == ["Default", "Profile 1"])
    }

    @Test func neverListsBookmarksPasswordsOrSettings() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try makeChrome(fx)
        let trace = try #require(await scan(fx).first)

        let names = Set(trace.files.map(\.lastPathComponent))
        #expect(names == ["History", "History-journal", "Favicons", "Visited Links", "Top Sites", "Shortcuts", "DownloadMetadata", "Cookies"])
        for kept in ["Bookmarks", "Login Data", "Web Data", "Preferences", "Local State", "manifest.json", "Tabs_1"] {
            #expect(!names.contains(kept))
        }
        // Only files are removed from a profile, never the profile or a folder in it.
        #expect(trace.files.allSatisfy { !FSScan.isFolder($0) })
        #expect(trace.files.allSatisfy { !$0.path.contains("System Profile") && !$0.path.contains("Guest Profile") })
        // Caches are emptied below ~/Library/Caches only.
        #expect(trace.folders.allSatisfy { $0.path.hasPrefix(fx.url("~/Library/Caches/Google/Chrome").path + "/") })
        // Traces are deleted, and every request waits for the browser to be closed.
        let requests = trace.requests()
        #expect(requests.map(\.method) == [.delete, .deleteContents])
        #expect(requests.allSatisfy { $0.requiresClosedApps == ["com.google.Chrome"] && $0.section == .protection })
    }

    @Test func clearingRemovesHistoryAndCachesAndNothingElse() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try makeChrome(fx)
        let trace = try #require(await scan(fx).first)

        let summary = await PrivacyTraceCleaner(context: fx.context).clear([trace])
        #expect(summary.freedBytes > 0)
        #expect(summary.outcomes.allSatisfy { $0.skipped == nil && $0.failures.isEmpty })

        for profile in ["Default", "Profile 1"] {
            for gone in ["History", "History-journal", "Favicons", "Visited Links", "Top Sites", "Shortcuts", "DownloadMetadata", "Network/Cookies"] {
                #expect(!fx.exists("\(chrome)/\(profile)/\(gone)"), "\(gone) should be gone")
            }
            for kept in ["Bookmarks", "Login Data", "Web Data", "Preferences", "Extensions/abc/manifest.json", "Sessions/Tabs_1"] {
                #expect(fx.exists("\(chrome)/\(profile)/\(kept)"), "\(kept) must stay")
            }
            // The cache folder is emptied and kept.
            #expect(fx.exists("\(chromeCaches)/\(profile)"))
            #expect(FSScan.children(fx.url("\(chromeCaches)/\(profile)")).isEmpty)
        }
        #expect(fx.exists("\(chrome)/Local State"))
        #expect(fx.exists("\(chrome)/System Profile/Preferences"))

        let message = PrivacyTraceCleaner.describe(summary, traces: [trace])
        #expect(message.hasPrefix("Cleared "))
        #expect(message.hasSuffix("of traces from Google Chrome."))

        // A second look finds nothing left to clear.
        let after = try #require(await scan(fx).first)
        #expect(!after.clearable)
        #expect(after.requests().isEmpty)
    }

    @Test func leavesABrowserAloneWhileItIsOpen() async throws {
        let closed = try ProtectionFixture()
        defer { closed.cleanUp() }
        try makeChrome(closed)
        let fx = try closed.with(running: ["com.google.Chrome"])
        let trace = try #require(await scan(fx).first)

        let summary = await PrivacyTraceCleaner(context: fx.context).clear([trace])
        #expect(summary.freedBytes == 0)
        #expect(summary.outcomes.allSatisfy { $0.skipped == "Google Chrome is open" })
        #expect(fx.exists("\(chrome)/Default/History"))
        #expect(fx.exists("\(chromeCaches)/Default/Cache/Cache_Data/f_0001"))
        #expect(PrivacyTraceCleaner.describe(summary, traces: [trace]) == "Google Chrome was left alone: Google Chrome is open.")
    }

    /// A cache folder that is a link must not lead the clean into the user's own files.
    @Test func neverFollowsALinkToTheUsersFiles() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try makeChrome(fx)
        let before = try #require(await scan(fx).first)
        try fx.write("~/Documents/Default/thesis.txt")
        try fx.write("~/Documents/Cookies")
        let files = FileManager.default
        // The whole cache folder, and a folder inside a profile, now lead to Documents.
        try files.removeItem(at: fx.url(chromeCaches))
        try files.createSymbolicLink(at: fx.url(chromeCaches), withDestinationURL: fx.url("~/Documents"))
        try files.removeItem(at: fx.url("\(chrome)/Default/Network"))
        try files.createSymbolicLink(at: fx.url("\(chrome)/Default/Network"), withDestinationURL: fx.url("~/Documents"))

        let after = try #require(await scan(fx).first)
        #expect(after.folders.isEmpty)
        #expect(!after.files.contains { $0.path.hasSuffix("Default/Network/Cookies") })

        // Even with the list made before the links were there.
        _ = await PrivacyTraceCleaner(context: fx.context).clear([before])
        #expect(!fx.exists("\(chrome)/Default/History"))
        #expect(fx.exists("~/Documents/Default/thesis.txt"))
        #expect(fx.exists("~/Documents/Cookies"))
    }

    /// The cleaner takes the name of a trace, never paths, from whoever calls it.
    @Test func aMadeUpTraceRemovesNothing() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let file = try fx.write("~/Documents/thesis.txt")
        let fake = PrivacyTrace(
            id: "safari", name: "Safari", detail: "", holds: "", files: [file], folders: [fx.url("~/Documents")])
        let summary = await PrivacyTraceCleaner(context: fx.context).clear([fake])
        #expect(summary.removedItems == 0)
        #expect(fx.exists("~/Documents/thesis.txt"))
        #expect(PrivacyTraceCleaner.describe(summary, traces: [fake]) == "Safari was left alone: there is nothing left that Sauber can clear.")
    }

    @Test func aDryRunChangesNothing() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try makeChrome(fx)
        let trace = try #require(await scan(fx).first)
        let summary = await PrivacyTraceCleaner(context: fx.context).clear([trace], dryRun: true)
        #expect(summary.dryRun)
        #expect(summary.freedBytes > 0)
        #expect(fx.exists("\(chrome)/Default/History"))
    }

    @Test func safariKeepsBookmarksCookiesAndWebsiteData() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try fx.writeHistory(
            "~/Library/Safari/History.db", create: "CREATE TABLE history_items(id INTEGER PRIMARY KEY, url TEXT, visit_count INTEGER)",
            insert: "INSERT INTO history_items(url, visit_count) VALUES(?, 1)",
            urls: ["https://apple.example/", "https://apple.example/mac", "https://weather.example/today"])
        for file in ["History.db-wal", "Downloads.plist", "RecentlyClosedTabs.plist", "Bookmarks.plist", "ReadingListArchives/x", "CloudTabs.db"] {
            try fx.write("~/Library/Safari/\(file)")
        }
        let container = "~/Library/Containers/com.apple.Safari/Data/Library"
        try fx.write("\(container)/Caches/com.apple.Safari/Cache.db")
        try fx.write("\(container)/Cookies/Cookies.binarycookies")
        try fx.write("\(container)/WebKit/WebsiteData/LocalStorage/site.localstorage")

        let trace = try #require(await scan(fx).first)
        #expect(trace.id == "safari")
        #expect(trace.holds == "2 sites")
        // The row says what is cleared, and cookies are not part of it.
        #expect(trace.detail == "History, download list, caches")
        #expect(Set(trace.files.map(\.lastPathComponent)) == ["History.db", "History.db-wal", "Downloads.plist", "RecentlyClosedTabs.plist"])

        let summary = await PrivacyTraceCleaner(context: fx.context).clear([trace])
        #expect(summary.outcomes.allSatisfy { $0.failures.isEmpty })
        #expect(!fx.exists("~/Library/Safari/History.db"))
        #expect(!fx.exists("~/Library/Safari/Downloads.plist"))
        #expect(!fx.exists("\(container)/Caches/com.apple.Safari"))
        #expect(fx.exists("\(container)/Caches"))
        #expect(fx.exists("~/Library/Safari/Bookmarks.plist"))
        #expect(fx.exists("~/Library/Safari/ReadingListArchives/x"))
        #expect(fx.exists("~/Library/Safari/CloudTabs.db"))
        #expect(fx.exists("\(container)/Cookies/Cookies.binarycookies"))
        #expect(fx.exists("\(container)/WebKit/WebsiteData/LocalStorage/site.localstorage"))
    }

    @Test func firefoxKeepsItsHistoryBecauseBookmarksShareTheFile() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let profile = "~/Library/Application Support/Firefox/Profiles/abcd1234.default-release"
        try fx.writeHistory(
            "\(profile)/places.sqlite", create: "CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url TEXT, visit_count INTEGER)",
            insert: "INSERT INTO moz_places(url, visit_count) VALUES(?, 2)", urls: ["https://mozilla.example/", "https://docs.example/page"])
        try fx.write("\(profile)/cookies.sqlite")
        try fx.write("\(profile)/logins.json")
        try fx.write("\(profile)/key4.db")
        try fx.write("~/Library/Caches/Firefox/Profiles/abcd1234.default-release/cache2/entries/AAAA")

        let trace = try #require(await scan(fx).first)
        #expect(trace.id == "firefox")
        #expect(trace.holds == "2 sites")
        #expect(trace.files.map(\.lastPathComponent) == ["cookies.sqlite"])

        // The Developer Edition uses the same profiles, so it must be closed too.
        let open = try fx.with(running: ["org.mozilla.firefoxdeveloperedition"])
        let refused = await PrivacyTraceCleaner(context: open.context).clear([trace])
        #expect(refused.outcomes.allSatisfy { $0.skipped != nil })
        #expect(fx.exists("\(profile)/cookies.sqlite"))

        _ = await PrivacyTraceCleaner(context: fx.context).clear([trace])
        #expect(!fx.exists("\(profile)/cookies.sqlite"))
        #expect(fx.exists("\(profile)/places.sqlite"))
        #expect(fx.exists("\(profile)/logins.json"))
        #expect(fx.exists("\(profile)/key4.db"))
        #expect(!fx.exists("~/Library/Caches/Firefox/Profiles/abcd1234.default-release/cache2"))
    }

    @Test func recentItemsCountsEntriesAndSparesTheSidebar() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let folder = "~/Library/Application Support/com.apple.sharedfilelist"
        func list(_ entries: Int) throws -> Data {
            let items = (0..<entries).map { ["Name": "item \($0)", "Bookmark": Data([1, 2, 3])] as NSDictionary }
            return try NSKeyedArchiver.archivedData(withRootObject: ["items": items, "properties": [:]] as NSDictionary, requiringSecureCoding: true)
        }
        try fx.write("\(folder)/com.apple.LSSharedFileList.RecentDocuments.sfl3", list(10))
        try fx.write("\(folder)/com.apple.LSSharedFileList.RecentApplications.sfl3", list(4))
        try fx.write("\(folder)/com.apple.LSSharedFileList.ApplicationRecentDocuments/com.apple.textedit.sfl3", list(3))
        try fx.write("\(folder)/com.apple.LSSharedFileList.FavoriteItems.sfl3", list(7))
        try fx.write("\(folder)/com.apple.LSSharedFileList.FavoriteVolumes.sfl3", list(2))
        try fx.write("\(folder)/com.apple.LSSharedFileList.ProjectsItems.sfl3", list(1))

        let trace = try #require(await scan(fx).first)
        #expect(trace.id == "recentItems")
        #expect(trace.holds == "17 entries")
        #expect(trace.bytes == nil)
        #expect(trace.files.count == 3)
        #expect(trace.files.allSatisfy { !$0.lastPathComponent.contains("Favorite") && !$0.lastPathComponent.contains("Projects") })

        _ = await PrivacyTraceCleaner(context: fx.context).clear([trace])
        #expect(!fx.exists("\(folder)/com.apple.LSSharedFileList.RecentDocuments.sfl3"))
        #expect(!fx.exists("\(folder)/com.apple.LSSharedFileList.ApplicationRecentDocuments/com.apple.textedit.sfl3"))
        #expect(fx.exists("\(folder)/com.apple.LSSharedFileList.FavoriteItems.sfl3"))
        #expect(fx.exists("\(folder)/com.apple.LSSharedFileList.FavoriteVolumes.sfl3"))
        #expect(fx.exists("\(folder)/com.apple.LSSharedFileList.ProjectsItems.sfl3"))
    }

    @Test func aFolderMacOSGuardsIsReportedAsUnreadable() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try fx.write("~/Library/Safari/History.db")
        let safari = fx.url("~/Library/Safari")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: safari.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: safari.path) }

        let trace = try #require(await scan(fx).first)
        #expect(trace.id == "safari")
        #expect(!trace.clearable)
        #expect(trace.blocked == "Sauber cannot read this without Full Disk Access")
        #expect(trace.holds == "Not readable")
        #expect(trace.settingsURL?.hasSuffix("Privacy_AllFiles") == true)
        #expect(trace.detail == "Needs Full Disk Access")
        #expect(trace.requests().isEmpty)
        // Asked to clear it anyway, the cleaner does nothing.
        let summary = await PrivacyTraceCleaner(context: fx.context).clear([trace])
        #expect(summary.outcomes.isEmpty)
    }

    @Test func browsersThatAreNotInstalledHaveNoRow() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        // Other apps put their helpers in the folders of browsers that were never installed.
        try fx.write("~/Library/Application Support/Vivaldi/NativeMessagingHosts/com.example.helper.json")
        try fx.folder("~/Library/Application Support/Chromium")
        #expect(await scan(fx).isEmpty)
    }

    @Test func aCleanThatGoesToTheTrashSaysSo() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try makeChrome(fx)
        fx.context.settings.update { $0.cacheRemoval = .trash }
        let trace = try #require(await scan(fx).first)
        let summary = await PrivacyTraceCleaner(context: fx.context).clear([trace])
        #expect(!fx.exists("\(chrome)/Default/History"))
        #expect(fx.exists("~/.Trash/History"))
        #expect(PrivacyTraceCleaner.describe(summary, traces: [trace], toTrash: true).hasSuffix("They are in the Trash until you empty it."))
    }

    /// A path the user excluded inside a cache folder stays when the folder is emptied.
    @Test func anExcludedPathInsideACacheStays() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try makeChrome(fx)
        let trace = try #require(await scan(fx).first)
        fx.context.settings.update { $0.exclusions = ["\(chromeCaches)/Default/Code Cache"] }
        let summary = await PrivacyTraceCleaner(context: fx.context).clear([trace])
        #expect(fx.exists("\(chromeCaches)/Default/Code Cache/js/index"))
        #expect(!fx.exists("\(chromeCaches)/Default/Cache"))
        #expect(PrivacyTraceCleaner.describe(summary, traces: [trace]).contains("could not be cleared completely"))
    }

    @Test func excludedFoldersAreSkipped() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try makeChrome(fx)
        let traces = await PrivacyTraceScanner(env: fx.env, exclusions: ["~/Library/Application Support/Google"], wifi: { nil }).scan()
        #expect(traces.isEmpty)
    }

    @Test func wifiNetworksAreListedNotCleared() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let traces = await scan(fx, wifi: ["Home", "Office", "Café Guest"])
        let trace = try #require(traces.first)
        #expect(trace.id == "wifi")
        #expect(trace.holds == "3 saved")
        #expect(!trace.clearable)
        #expect(trace.requests().isEmpty)
        #expect(trace.settingsURL == "x-apple.systempreferences:com.apple.wifi-settings-extension")
    }

    @Test func readsNetworksetup() {
        let ports = """

        Hardware Port: Ethernet
        Device: en0
        Ethernet Address: bc:74:ea:00:00:01

        Hardware Port: Wi-Fi
        Device: en1
        Ethernet Address: bc:74:ea:00:00:02

        Hardware Port: Thunderbolt Bridge
        Device: bridge0
        Ethernet Address: 36:5f:18:00:00:03
        """
        #expect(WiFiNetworks.device(inHardwarePorts: ports) == "en1")
        #expect(WiFiNetworks.device(inHardwarePorts: "Hardware Port: Ethernet\nDevice: en0\n") == nil)

        let preferred = "Preferred networks on en1:\n\tHome\n\tOffice 5G\n\tCafé Guest\n"
        #expect(WiFiNetworks.saved(inPreferredNetworks: preferred) == ["Home", "Office 5G", "Café Guest"])
        #expect(WiFiNetworks.saved(inPreferredNetworks: "en0 is not a Wi-Fi interface.\n** Error: Error obtaining wireless information.\n").isEmpty)
    }

    @Test func hostsAreReadFromAddresses() {
        #expect(SQLiteReader.host(of: "https://www.Example.com/path?x=1") == "www.example.com")
        #expect(SQLiteReader.host(of: "http://user:pw@host.example:8080/") == "host.example")
        #expect(SQLiteReader.host(of: "https://example.com") == "example.com")
        #expect(SQLiteReader.host(of: "file:///Users/someone/a.pdf") == nil)
        #expect(SQLiteReader.host(of: "about:blank") == nil)
    }

    @Test func theDemoFindsNothingOnDisk() async {
        let traces = await PrivacyTraceScanner(env: .demo(), wifi: { ["never asked"] }).scan()
        #expect(traces.isEmpty)
    }
}
