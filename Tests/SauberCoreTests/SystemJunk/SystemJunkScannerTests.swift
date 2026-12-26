import Foundation
import Testing
@testable import SauberCore

@Suite struct SystemJunkScannerTests {
    private let big = SystemJunkFixture.big

    // MARK: - Logs

    @Test func logsGetARowEachAndSmallOnesAreFolded() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Logs/Big App/a.log", bytes: big)
        try fx.file("~/Library/Logs/Big App/b.log")
        try fx.file("~/Library/Logs/Tiny One/x.log")
        try fx.file("~/Library/Logs/loose.log")
        try fx.file("~/Library/Logs/another.log")
        try fx.file("~/Library/Logs/.hidden")

        let context = fx.context()
        let report = await SystemJunkScanner(context: context).scan()
        let logs = report[.logs]

        #expect(logs.items.map(\.title) == ["Big App", "3 smaller logs"])
        let bigRow = try #require(logs.row("Big App"))
        #expect(bigRow.evidence == "~/Library/Logs/Big App")
        #expect(bigRow.what == "Folder of log files")
        #expect(bigRow.files == 2)
        #expect(bigRow.entries == 1)
        #expect(bigRow.bytes >= Int64(big))
        #expect(bigRow.selected)
        #expect(bigRow.isCleanable)
        // A folder of logs is emptied and kept, so an app that is running still finds it.
        #expect(bigRow.parts.map(\.method) == [.deleteContents])
        #expect(bigRow.shownPaths(context.env) == ["~/Library/Logs/Big App"])

        let folded = try #require(logs.row("3 smaller logs"))
        #expect(folded.isFolded)
        #expect(folded.entries == 3)
        #expect(folded.evidence == "~/Library/Logs")
        #expect(folded.shownPaths(context.env) == [
            "~/Library/Logs/Tiny One", "~/Library/Logs/another.log", "~/Library/Logs/loose.log",
        ])
        // Loose files are removed; the folder among them is emptied.
        #expect(Set(folded.parts.map(\.method)) == [.delete, .deleteContents])
        #expect(!folded.canBeExcluded)

        #expect(logs.entries == 4)
        #expect(!report.items.flatMap(\.paths).contains { $0.lastPathComponent == ".hidden" })
    }

    @Test func logsOfAnOpenAppAreHeldBack() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Logs/Train at Home/main.log", bytes: big)
        try fx.file("~/Library/Logs/Quiet App/main.log", bytes: big)

        // The app runs from a folder Sauber does not list; its bundle ID carries its name.
        let context = fx.context(running: ["com.electron.train-at-home"])
        let logs = await SystemJunkScanner(context: context).scan()[.logs]

        #expect(logs.items.map(\.title) == ["Quiet App", "Train at Home"])
        #expect(logs.row("Train at Home")?.blocked == "Train at Home is open")
        #expect(logs.row("Train at Home")?.selected == false)
        #expect(logs.row("Quiet App")?.isCleanable == true)
        #expect(logs.bytes == logs.row("Quiet App")?.bytes)
    }

    // MARK: - App caches

    @Test func appCachesLeaveOutSystemDeveloperBrowserAndUpdaterFolders() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.app("Big Example", bundleID: "com.example.big")
        try fx.file("~/Library/Caches/com.example.big/data.bin", bytes: big)
        try fx.file("~/Library/Caches/com.example.big/org.sparkle-project.Sparkle/PersistentDownloads/update.zip")
        try fx.file("~/Library/Caches/com.apple.nsurlsessiond/Downloads/x")
        try fx.file("~/Library/Caches/com.apple.helpd/Cache.db")
        try fx.file("~/Library/Caches/CloudKit/x")
        try fx.file("~/Library/Caches/TemporaryItems/x")
        try fx.file("~/Library/Caches/go-build/00/x")
        try fx.file("~/Library/Caches/Small Thing/x")
        try fx.file("~/Library/Caches/Google/Chrome/Default/Cache/data_0")
        try fx.file("~/Library/Caches/Google/AndroidStudio2025.1/x")
        try fx.file("~/Library/Caches/Google/Other/x")
        try fx.file("~/Library/Caches/com.example.squirrel.ShipIt/update.zip")
        try fx.file("~/Library/Caches/\(AppInfo.bundleID)/x")
        try fx.file("~/Library/Caches/.DS_Store")

        let context = fx.context()
        let report = await SystemJunkScanner(context: context).scan()
        let caches = report[.appCaches]

        // The big cache carries the name of its app; the three small ones are folded.
        #expect(caches.items.map(\.title) == ["Big Example", "3 smaller caches"])
        let bigRow = try #require(caches.row("Big Example"))
        #expect(bigRow.evidence == "~/Library/Caches/com.example.big")
        #expect(bigRow.requiresClosedApps == ["com.example.big"])
        // Sparkle's folder belongs to the updater kind, so the row removes the rest only.
        #expect(bigRow.shownPaths(context.env) == ["~/Library/Caches/com.example.big/data.bin"])

        let folded = try #require(caches.row("3 smaller caches"))
        #expect(folded.shownPaths(context.env) == [
            "~/Library/Caches/Google/Other", "~/Library/Caches/Small Thing", "~/Library/Caches/com.apple.helpd",
        ])

        let all = caches.items.flatMap { $0.shownPaths(context.env) }
        for left in ["nsurlsessiond", "CloudKit", "TemporaryItems", "go-build", "Chrome", "AndroidStudio", "Sparkle", "ShipIt", AppInfo.bundleID, ".DS_Store"] {
            #expect(!all.contains { $0.contains(left) }, "\(left) must not be an app cache")
        }
    }

    @Test func theCacheOfAnOpenAppIsShownAndHeldBack() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.app("Open Example", bundleID: "com.example.open")
        try fx.file("~/Library/Caches/com.example.open/data.bin", bytes: big)
        try fx.file("~/Library/Caches/com.example.open.helper/x")
        try fx.file("~/Library/Caches/com.example.closed/data.bin", bytes: big)

        let context = fx.context(running: ["com.example.open"])
        let report = await SystemJunkScanner(context: context).scan()
        let caches = report[.appCaches]

        #expect(caches.items.map(\.title) == ["com.example.closed", "Open Example", "com.example.open.helper"])
        let open = try #require(caches.row("Open Example"))
        #expect(open.blocked == "Open Example is open")
        #expect(!open.selected)
        #expect(!open.isCleanable)
        // A helper of the open app is held back with it.
        #expect(caches.row("com.example.open.helper")?.blocked == "Open Example is open")

        // What is held back is neither found nor selected, and no request is made for it.
        let closed = try #require(caches.row("com.example.closed"))
        #expect(caches.bytes == closed.bytes)
        #expect(caches.blockedBytes == open.bytes + (caches.row("com.example.open.helper")?.bytes ?? 0))
        #expect(report.totals.foundBytes == closed.bytes)
        #expect(report.totals.safeBytes == closed.bytes)
        #expect(report.totals.reviewBytes == 0)
        #expect(report.defaultCleanRequests().map(\.id) == [closed.id])
    }

    // MARK: - Browser caches

    @Test func browserCachesAreCacheFoldersOnlyAndNeedTheBrowserClosed() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Caches/Google/Chrome/Default/Cache/data_0")
        try fx.file("~/Library/Caches/Google/Chrome/Default/Code Cache/js/x")
        try fx.file("~/Library/Caches/com.google.Chrome/Cache.db")
        try fx.file("~/Library/Caches/Firefox/Profiles/abc.default/cache2/entries/x")
        try fx.file("~/Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari/WebKitCache/x")
        // Safari's protection data, not its cache.
        try fx.file("~/Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari.SafeBrowsing/x")
        // Profiles: history, cookies, bookmarks. Never listed.
        try fx.file("~/Library/Application Support/Google/Chrome/Default/History")
        try fx.file("~/Library/Application Support/Google/Chrome/Default/Cookies")
        try fx.file("~/Library/Application Support/Firefox/Profiles/abc.default/places.sqlite")
        try fx.file("~/Library/Safari/History.db")

        let context = fx.context(running: ["org.mozilla.firefox"])
        let report = await SystemJunkScanner(context: context).scan()
        let browsers = report[.browserCaches]

        #expect(browsers.items.map(\.title) == ["Google Chrome", "Safari", "Firefox"])
        let chrome = try #require(browsers.row("Google Chrome"))
        #expect(chrome.shownPaths(context.env) == ["~/Library/Caches/Google/Chrome", "~/Library/Caches/com.google.Chrome"])
        #expect(chrome.requiresClosedApps == ["com.google.Chrome"])
        #expect(chrome.parts.allSatisfy { $0.method == .deleteContents })
        #expect(chrome.files == 3)
        #expect(chrome.entries == 1)
        #expect(chrome.selected)

        let safari = try #require(browsers.row("Safari"))
        #expect(safari.shownPaths(context.env) == ["~/Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari"])

        let firefox = try #require(browsers.row("Firefox"))
        #expect(firefox.blocked == "Firefox is open")
        #expect(!firefox.selected)

        let everything = report.items.flatMap { $0.shownPaths(context.env) }
        #expect(!everything.contains { $0.contains("Application Support") || $0.contains("Library/Safari") })
        // The browser's folders are not listed a second time as app caches.
        #expect(report[.appCaches].items.isEmpty)
        #expect(!report.defaultCleanRequests().contains { $0.id.hasPrefix(firefox.id) })
    }

    // MARK: - Updater leftovers

    @Test func updaterLeftoversAreFoundWithTheAppThatOwnsThem() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.app("Squirrel Example", bundleID: "com.example.squirrel")
        try fx.app("T3 Code", bundleID: "com.t3tools.t3code", updaterFolder: "t3code-updater")
        try fx.file("~/Library/Caches/Homebrew/downloads/abc--pkg.tar.gz", bytes: big + 3_000_000)
        try fx.file("~/Library/Caches/Homebrew/api/formula.jws.json")
        try fx.file("~/Library/Caches/com.example.squirrel.ShipIt/update.abc/App.zip", bytes: big + 2_000_000)
        try fx.file("~/Library/Caches/t3code-updater/pending/update.zip", bytes: big + 1_000_000)
        try fx.file("~/Library/Caches/com.example.sparkle/org.sparkle-project.Sparkle/PersistentDownloads/u.dmg", bytes: big)
        // Written a moment ago: an update may be on its way in.
        try fx.file("~/Library/Caches/com.example.fresh.ShipIt/update.zip", bytes: big, daysOld: 0)

        let context = fx.context()
        let report = await SystemJunkScanner(context: context).scan()
        let updaters = report[.updaterLeftovers]

        #expect(updaters.items.map(\.title) == ["Homebrew downloads", "Squirrel Example", "T3 Code", "com.example.sparkle", "fresh"])

        let brew = try #require(updaters.row("Homebrew downloads"))
        #expect(brew.shownPaths(context.env) == ["~/Library/Caches/Homebrew/downloads"])
        #expect(brew.parts.map(\.method) == [.deleteContents])
        #expect(brew.what == "Downloaded package archives")

        let squirrel = try #require(updaters.row("Squirrel Example"))
        #expect(squirrel.shownPaths(context.env) == ["~/Library/Caches/com.example.squirrel.ShipIt"])
        #expect(squirrel.requiresClosedApps == ["com.example.squirrel"])
        #expect(squirrel.parts.map(\.method) == [.deleteContents])

        // electron-updater: the app names its download folder in app-update.yml.
        let electron = try #require(updaters.row("T3 Code"))
        #expect(electron.shownPaths(context.env) == ["~/Library/Caches/t3code-updater"])
        #expect(electron.requiresClosedApps == ["com.t3tools.t3code"])

        let sparkle = try #require(updaters.row("com.example.sparkle"))
        #expect(sparkle.shownPaths(context.env) == ["~/Library/Caches/com.example.sparkle/org.sparkle-project.Sparkle"])
        #expect(sparkle.requiresClosedApps == ["com.example.sparkle"])

        let fresh = try #require(updaters.row("fresh"))
        #expect(fresh.blocked == "Changed a moment ago. An update may be running")
        #expect(!fresh.selected)
        #expect(!report.defaultCleanRequests().contains { $0.id == fresh.id })

        // The rest of Homebrew's cache is the Developer section's.
        #expect(report[.appCaches].row("Homebrew") == nil)
        // An app's cache folder that holds nothing but Sparkle's files is no app cache.
        #expect(report[.appCaches].row("com.example.sparkle") == nil)
    }

    @Test func anUpdaterFolderOfARunningAppIsHeldBack() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Caches/@exampledesktop-updater/pending/update.zip", bytes: big)
        try fx.file("~/Library/Caches/com.example.app.ShipIt/update.zip", bytes: big)

        let context = fx.context(running: ["ai.example.desktop", "com.example.app"])
        let updaters = await SystemJunkScanner(context: context).scan()[.updaterLeftovers]

        #expect(updaters.cleanable.isEmpty)
        #expect(updaters.items.count == 2)
        #expect(updaters.items.allSatisfy { $0.blocked?.hasSuffix("is open") == true })
    }

    // MARK: - Thumbnail caches

    @Test func theThumbnailCacheIsClearedWithTheSystemsOwnTool() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        let cacheFolder = try fx.folder("/private/var/folders/xx/C")
        let data = try fx.file("/private/var/folders/xx/C/com.apple.quicklook.ThumbnailsAgent/com.apple.QuickLook.thumbnailcache/thumbnails.data")
        let bin = try fx.tool("qlmanage", script: "[ \"$1\" = \"-r\" ] && [ \"$2\" = \"cache\" ] && rm -f '\(data.path)'")

        // Without the tool the cache is shown and left alone.
        let bare = fx.context()
        let without = await SystemJunkScanner(context: bare, userCacheDirectory: cacheFolder).scan()[.thumbnailCaches]
        #expect(without.items.count == 1)
        #expect(without.items.first?.blocked == "qlmanage was not found")
        #expect(without.bytes == 0)

        let context = fx.context(tools: [bin])
        let scanner = SystemJunkScanner(context: context, userCacheDirectory: cacheFolder)
        let report = await scanner.scan()
        let row = try #require(report[.thumbnailCaches].items.first)
        #expect(row.title == "Quick Look thumbnails")
        #expect(row.evidence == "qlmanage -r cache")
        #expect(row.source == .command)
        #expect(row.parts.map(\.method) == [.command(tool: "qlmanage", arguments: ["-r", "cache"])])
        #expect(row.selected)
        #expect(row.bytes > 0)

        let plan = await scanner.cleanRequests(for: [row])
        #expect(plan.held.isEmpty)
        let summary = await context.engine.run(plan.requests)
        #expect(summary.freedBytes == row.bytes)
        #expect(!FSScan.exists(data))
        #expect(summary.outcomes.allSatisfy { $0.failures.isEmpty && $0.skipped == nil })
    }

    @Test func placesThatCannotBeReadAreLeftOutAndNamed() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        let cacheFolder = try fx.folder("/private/var/folders/xx/C")
        let thumbnails = try fx.folder("/private/var/folders/xx/C/com.apple.quicklook.ThumbnailsAgent/com.apple.QuickLook.thumbnailcache")
        try fx.file("/private/var/folders/xx/C/com.apple.quicklook.ThumbnailsAgent/com.apple.QuickLook.thumbnailcache/thumbnails.data")
        let safari = try fx.folder("~/Library/Caches/com.apple.Safari")
        try fx.file("~/Library/Caches/com.apple.Safari/WebKitCache/x")
        try fx.file("~/Library/Logs/Big App/a.log", bytes: big)
        // What macOS does to folders it guards: they are there, and cannot be opened.
        let sealed = [thumbnails, safari]
        for folder in sealed {
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
        }
        defer {
            for folder in sealed {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            }
        }

        let bin = try fx.tool("qlmanage", script: "exit 0")
        let report = await SystemJunkScanner(context: fx.context(tools: [bin]), userCacheDirectory: cacheFolder).scan()

        // The scan goes on: the logs are found, the sealed places are named and left out.
        #expect(report[.logs].items.map(\.title) == ["Big App"])
        #expect(report[.thumbnailCaches].items.isEmpty)
        #expect(report[.browserCaches].items.isEmpty)
        #expect(report.unreadable == [
            SystemJunkUnreadable(kind: .browserCaches, name: "Safari cache"),
            SystemJunkUnreadable(kind: .thumbnailCaches, name: "Quick Look thumbnails"),
        ])
        #expect(!report.defaultCleanRequests().flatMap(\.paths).contains { $0.path.contains("Safari") || $0.path.contains("QuickLook") })
    }

    @Test func withoutAKnownCacheFolderThereIsNoThumbnailRow() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Logs/a.log")
        // A stand-in root has no per-user cache folder unless the test names one.
        let report = await SystemJunkScanner(context: fx.context()).scan()
        #expect(report[.thumbnailCaches].items.isEmpty)
        #expect(report.kinds.map(\.id) == SystemJunkKindID.allCases)
    }

    // MARK: - Exclusions

    @Test func excludedPlacesAreLeftOutAndSurviveAClean() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Logs/Keep Me/a.log", bytes: big)
        try fx.file("~/Library/Logs/Other/b.log", bytes: big)
        try fx.file("~/Library/Caches/com.example.app/keep/k.bin")
        try fx.file("~/Library/Caches/com.example.app/drop/d.bin", bytes: big)

        let context = fx.context()
        context.settings.update {
            $0.exclusions = ["~/Library/Logs/Keep Me", "~/Library/Caches/com.example.app/keep"]
        }
        let report = await SystemJunkScanner(context: context).scan()

        #expect(report[.logs].items.map(\.title) == ["Other"])
        // An exclusion inside a cache folder splits the row around it.
        let cache = try #require(report[.appCaches].row("com.example.app"))
        #expect(cache.shownPaths(context.env) == ["~/Library/Caches/com.example.app/drop"])

        let summary = await context.engine.run(report.defaultCleanRequests())
        #expect(summary.freedBytes > 0)
        #expect(fx.exists("~/Library/Logs/Keep Me/a.log"))
        #expect(fx.exists("~/Library/Caches/com.example.app/keep/k.bin"))
        #expect(!fx.exists("~/Library/Logs/Other/b.log"))
        #expect(!fx.exists("~/Library/Caches/com.example.app/drop/d.bin"))
    }

    // MARK: - Left alone

    @Test func theTrashIsMeasuredAndNeverCleaned() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/.Trash/old-holiday.zip", bytes: 40_000)
        try fx.file("~/Library/Logs/Big App/a.log", bytes: big)

        let report = await SystemJunkScanner(context: fx.context()).scan()

        #expect((report.trashBytes ?? 0) >= 40_000)
        #expect(report.leftAlone.map(\.title) == ["Language files", "Document versions", "Trash"])
        #expect(!report.items.flatMap(\.paths).contains { $0.path.contains("/.Trash") })
        #expect(!report.defaultCleanRequests().flatMap(\.paths).contains { $0.path.contains("/.Trash") })
        #expect(report.headline == "Logs, app caches, browser caches, updater leftovers")
        #expect(report.unreadable.isEmpty)
    }

    @Test func anEmptyHomeGivesAnEmptyReport() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        let report = await SystemJunkScanner(context: fx.context()).scan()
        #expect(report.totals == .zero)
        #expect(report.items.isEmpty)
        #expect(report.trashBytes == nil)
        #expect(report.defaultCleanRequests().isEmpty)
        #expect(report.kindsFound == 0)
    }

    // MARK: - Totals

    @Test func foundAndSafeAreTheSumOfWhatIsSelected() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Logs/Big App/a.log", bytes: big)
        try fx.file("~/Library/Logs/small.log")
        try fx.file("~/Library/Caches/com.example.big/data.bin", bytes: big)
        try fx.file("~/Library/Caches/Google/Chrome/Default/Cache/data_0")
        try fx.file("~/Library/Caches/Homebrew/downloads/x.tar.gz")

        let report = await SystemJunkScanner(context: fx.context()).scan()
        let selected = report.items.filter(\.selected)

        #expect(selected.count == report.items.count)
        #expect(report.totals.foundBytes == selected.reduce(0) { $0 + $1.bytes })
        #expect(report.totals.safeBytes == report.totals.foundBytes)
        #expect(report.totals.reviewBytes == 0)
        #expect(report.totals.items == 5)
        #expect(report.kindsFound == 4)
        #expect(report.items.allSatisfy { !$0.why.isEmpty && !$0.whatHappens.isEmpty && !$0.evidence.isEmpty })
        // One request per part, each for this section.
        let requests = report.defaultCleanRequests()
        #expect(requests.count == report.items.reduce(0) { $0 + $1.parts.count })
        #expect(requests.allSatisfy { $0.section == .systemJunk })
        #expect(Set(requests.map(\.id)).count == requests.count)
    }

    // MARK: - Settings

    @Test func settingsCanSendCachesToTheTrashInstead() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Logs/Big App/a.log", bytes: big)
        try fx.file("~/Library/Logs/Big App/b.log")

        let context = fx.context()
        context.settings.update { $0.cacheRemoval = .trash }
        let report = await SystemJunkScanner(context: context).scan()
        let row = try #require(report[.logs].row("Big App"))

        // The request is the same as ever; the clean engine follows the setting.
        #expect(row.parts.map(\.method) == [.deleteContents])
        #expect(row.shownPaths(context.env) == ["~/Library/Logs/Big App"])

        // A dry run says what would go and changes nothing.
        let summary = await context.engine.run(report.defaultCleanRequests(), dryRun: true)
        #expect(summary.dryRun)
        #expect(summary.freedBytes == row.bytes)
        #expect(fx.exists("~/Library/Logs/Big App/a.log"))

        // The folder stays; what is in it is moved.
        let moved = await context.engine.run(report.defaultCleanRequests())
        #expect(moved.freedBytes == row.bytes)
        #expect(fx.contents("~/Library/Logs/Big App").isEmpty)
        #expect(fx.contents("~/.Trash") == ["a.log", "b.log"])
    }

    // MARK: - Things in a cache folder that are not cache

    @Test func aRepositoryInACacheFolderIsNeverOffered() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Caches/my-project/.git/HEAD")
        try fx.file("~/Library/Caches/my-project/Sources/work.swift", bytes: big)
        try fx.file("~/Library/Caches/tool/checkouts/lib/.git")
        try fx.file("~/Library/Caches/plain/x")

        let report = await SystemJunkScanner(context: fx.context()).scan()
        let caches = report[.appCaches]
        for name in ["my-project", "tool"] {
            let row = try #require(caches.row(name))
            #expect(row.isNotJunk)
            #expect(row.blocked == SystemJunkItem.holdsRepository)
            #expect(!row.selected)
        }
        #expect(report.defaultCleanRequests().flatMap(\.paths).map(\.lastPathComponent) == ["plain"])
    }

    @Test func aBrowserProfileInACacheFolderIsNeverOffered() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        // Tools that drive a browser keep the profile they are signed in with here.
        try fx.file("~/Library/Caches/ms-playwright-mcp/mcp-chrome-7ab21c/Default/Cookies")
        try fx.file("~/Library/Caches/robot/profiles/work/Local State")
        try fx.file("~/Library/Caches/robot/data.bin", bytes: big)
        try fx.file("~/Library/Caches/fox-driver/x1.default/key4.db")
        try fx.file("~/Library/Caches/safari-driver/work/Cookies.binarycookies")
        // An updater's folder inside splits the cache into parts; the profile's files are some.
        try fx.file("~/Library/Caches/com.example.kiosk/org.sparkle-project.Sparkle/update.zip")
        try fx.file("~/Library/Caches/com.example.kiosk/Cookies")
        try fx.file("~/Library/Caches/com.example.kiosk/data.bin")
        try fx.file("~/Library/Caches/Vendor/Tool/run/profile/Default/Network/Cookies")
        try fx.file("~/Library/Caches/Firefox/Profiles/x1.default/cookies.sqlite")
        // A folder that is only called so, and an ordinary browser cache.
        try fx.file("~/Library/Caches/plain/node_modules/cookies/index.js")
        try fx.file("~/Library/Caches/Google/Chrome/Default/Cache/Cache_Data/data_0")

        let scanner = SystemJunkScanner(context: fx.context())
        let report = await scanner.scan()
        #expect(report[.appCaches].row("ms-playwright-mcp") == nil)
        for row in ["robot", "fox-driver", "safari-driver", "Vendor", "com.example.kiosk"].map({ report[.appCaches].row($0) }) + [report[.browserCaches].row("Firefox")] {
            let row = try #require(row)
            #expect(row.blocked == SystemJunkItem.holdsProfile, "\(row.title)")
            #expect(row.isNotJunk && !row.selected && !row.isCleanable, "\(row.title)")
        }
        let paths = report.defaultCleanRequests().flatMap(\.paths).map(\.lastPathComponent)
        #expect(Set(paths) == ["plain", "Chrome", "org.sparkle-project.Sparkle"])
    }

    @Test func linksAreNeitherListedNorFollowed() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Documents/Chrome/thesis.txt", bytes: big)
        try fx.folder("~/Library/Caches")
        try fx.folder("~/Library/Logs")
        // "Google/Chrome" is a browser cache by its name and the user's folder in truth.
        for link in ["~/Library/Caches/Google", "~/Library/Caches/Linked", "~/Library/Logs/Linked"] {
            try FileManager.default.createSymbolicLink(at: fx.url(link), withDestinationURL: fx.url("~/Documents"))
        }
        let report = await SystemJunkScanner(context: fx.context()).scan()
        #expect(report.items.isEmpty)
    }

    @Test func aCacheNobodyClaimsIsLeftAloneWhileItChanges() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.app("Closed Example", bundleID: "com.example.closed")
        try fx.file("~/Library/Caches/some-tool/data.bin", bytes: big, daysOld: 0)
        try fx.file("~/Library/Caches/org.example.tool/data.bin", bytes: big, daysOld: 0)
        try fx.file("~/Library/Caches/com.example.closed/data.bin", bytes: big, daysOld: 0)

        let caches = await SystemJunkScanner(context: fx.context()).scan()[.appCaches]
        // A command-line tool cannot be seen running. An app that is closed can be ruled out.
        #expect(caches.row("some-tool")?.blocked == "Changed a moment ago. Something may be using it")
        #expect(caches.row("org.example.tool")?.blocked == "Changed a moment ago. Something may be using it")
        #expect(caches.row("Closed Example")?.selected == true)
    }

    // MARK: - The root helper

    @Test func systemFoldersAreLeftOutWithoutTheHelper() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("/Library/Logs/system.log", bytes: big)
        try fx.file("/Library/Caches/com.example.daemon/x", bytes: big)
        try fx.file("/private/var/log/install.log", bytes: big)

        let report = await SystemJunkScanner(context: fx.context()).scan()
        #expect(report.items.isEmpty)
        #expect(report.totals == .zero)
    }

    @Test func systemFoldersAreMeasuredAndClearedByTheHelperOnly() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Logs/Big App/a.log", bytes: big)
        let helper = JunkRecordingHelper(measured: 123_000_000, cleared: 120_000_000)
        let context = fx.context(helper: helper)
        let scanner = SystemJunkScanner(context: context)

        let report = await scanner.scan()
        let system = try #require(report[.logs].items.first { $0.id == SystemJunkScanner.systemRowID })
        #expect(system.source == .helper)
        #expect(system.bytes == 123_000_000)
        #expect(system.selected)
        #expect(system.parts.isEmpty)
        #expect(!system.canBeExcluded)
        #expect(report.totals.foundBytes == report[.logs].row("Big App")!.bytes + 123_000_000)
        // The engine is never asked to touch system folders.
        #expect(system.requests().isEmpty)
        #expect(!report.defaultCleanRequests().contains { $0.id == system.id })
        let plan = await scanner.cleanRequests(for: [system])
        #expect(plan.requests.isEmpty)
        #expect(await helper.tasks == [.measureSystemJunk])

        let rehearsal = await scanner.cleanSystemFolders(system, dryRun: true)
        #expect(rehearsal.freedBytes == 123_000_000)
        #expect(await helper.tasks == [.measureSystemJunk])

        let outcome = await scanner.cleanSystemFolders(system, dryRun: false)
        #expect(outcome.freedBytes == 120_000_000)
        #expect(outcome.failures.isEmpty)
        #expect(await helper.tasks == [.measureSystemJunk, .cleanSystemJunk])
        #expect(await context.log.entries().first?.title == "Clean system logs and caches")
    }

    @Test func theHelperIsNotAskedToClearAroundAnExclusion() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        let helper = JunkRecordingHelper(measured: 123_000_000, cleared: 120_000_000)
        let context = fx.context(helper: helper)
        let scanner = SystemJunkScanner(context: context)
        let before = await scanner.scan()
        let system = try #require(before.items.first { $0.source == .helper })

        // The helper cannot be told to spare a folder, so it is not asked at all.
        context.settings.update { $0.exclusions = ["/Library/Caches/com.example.daemon"] }
        let outcome = await scanner.cleanSystemFolders(system, dryRun: false)
        #expect(outcome.skipped == "Excluded in Settings")
        #expect(await scanner.scan().items.isEmpty)
        #expect(await helper.tasks == [.measureSystemJunk])
    }

    @Test func aHelperThatFailsLeavesTheRowOutOrSaysSo() async throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        let silent = JunkRecordingHelper(measured: 0, cleared: 0)
        let none = await SystemJunkScanner(context: fx.context(helper: silent)).scan()
        #expect(none.items.isEmpty)

        let broken = JunkRecordingHelper(measured: 50_000_000, cleared: 0, failsToClean: true)
        let scanner = SystemJunkScanner(context: fx.context(helper: broken))
        let report = await scanner.scan()
        let system = try #require(report.items.first { $0.source == .helper })
        let outcome = await scanner.cleanSystemFolders(system, dryRun: false)
        #expect(outcome.freedBytes == 0)
        #expect(outcome.skipped != nil)
    }

    // MARK: - Demo

    @Test func theDemoNeverTouchesTheDisk() async throws {
        let context = AppContext.demo()
        let scanner = SystemJunkScanner(context: context)
        let report = await scanner.scan()
        #expect(report.totals == SystemJunkReport.demo().totals)

        let plan = await scanner.cleanRequests(for: report.items)
        #expect(plan.requests.isEmpty)
        let summary = await context.engine.run(report.defaultCleanRequests())
        #expect(summary.freedBytes == 0)
        #expect(summary.outcomes.isEmpty)
    }
}

/// A stand-in root helper that is installed, answers the two system junk tasks and notes
/// what it was asked to do.
private actor JunkRecordingHelper: PrivilegedHelper {
    private(set) var tasks: [HelperTask] = []
    private let measured: Int64
    private let cleared: Int64
    private let failsToClean: Bool

    init(measured: Int64, cleared: Int64, failsToClean: Bool = false) {
        self.measured = measured
        self.cleared = cleared
        self.failsToClean = failsToClean
    }

    func status() async -> HelperStatus { .installed }
    func version() async -> String? { "1.0.0" }
    func install() async throws {}
    func uninstall() async throws {}

    func run(_ task: HelperTask) async throws -> HelperReply {
        tasks.append(task)
        switch task {
        case .measureSystemJunk:
            return HelperReply(ok: true, bytes: measured)
        case .cleanSystemJunk:
            if failsToClean { throw HelperError.failed("The helper tool stopped") }
            return HelperReply(ok: true, bytes: cleared)
        default:
            throw HelperError.failed("Not a System Junk task")
        }
    }
}
