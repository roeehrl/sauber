import Foundation
import Testing
@testable import SauberCore

@Suite struct SystemJunkReportTests {
    // MARK: - The mockup's data

    @Test func theDemoIsTheMockup() {
        let report = SystemJunkReport.demo()

        #expect(report.totals == SectionTotals(
            foundBytes: 18_600_000_000, safeBytes: 18_600_000_000, reviewBytes: 0, items: 2_163))
        #expect(report.headline == "Logs, app caches, browser caches, updater leftovers")
        #expect(report.attention == nil)
        #expect(report.kindsFound == 5)

        #expect(report.kinds.map(\.title) == ["Logs", "App caches", "Updater leftovers", "Browser caches", "Thumbnail caches"])
        #expect(report.kinds.map { SystemJunkFormat.size($0.bytes) } == ["8.4 GB", "5.9 GB", "2.2 GB", "1.6 GB", "0.5 GB"])
        #expect(ByteFormat.string(report.totals.foundBytes) == "18.6 GB")

        // The Logs table, row by row.
        let logs = report[.logs]
        #expect(logs.entries == 1_902)
        #expect(logs.items.map(\.title) == [
            "Rowing Trainer", "CoreSimulator", "DiagnosticReports", "Homebrew", "JetBrains", "Google",
            "Seat Planner", "com.apple.xcode", "1,894 smaller logs",
        ])
        #expect(logs.items.map { ByteFormat.string($0.bytes) } == [
            "7.9 GB", "212 MB", "96 MB", "61 MB", "48 MB", "41 MB", "17 MB", "11 MB", "14 MB",
        ])
        #expect(logs.items.map(\.evidence) == [
            "~/Library/Logs/Rowing Trainer", "~/Library/Logs/CoreSimulator", "~/Library/Logs/DiagnosticReports",
            "~/Library/Logs/Homebrew", "~/Library/Logs/JetBrains", "~/Library/Logs/Google",
            "~/Library/Logs/Seat Planner", "~/Library/Logs/com.apple.dt.Xcode", "~/Library/Logs and /Library/Logs",
        ])

        // The inspector's row.
        let first = logs.items[0]
        #expect(first.what == "Folder of log files")
        #expect(first.files == 14)
        #expect(first.why == "Logs record what an app did. The app starts new ones the next time it runs, so the only thing you lose is history you were not reading.")
        #expect(first.whatHappens == "Deleted right away. Logs never go to the Trash.")

        // Left alone, with the Trash at its size.
        #expect(report.leftAlone.map(\.title) == ["Language files", "Document versions", "Trash"])
        #expect(report.leftAlone.map(\.detail) == [
            "Small gain, and updates put them back.", "Deleting them erases file history.",
            "Holds your files. Yours to empty.",
        ])
        #expect(report.trashBytes.map { SystemJunkFormat.size($0) } == "0.5 GB")

        // Everything is selected, and nothing is held back.
        #expect(report.items.allSatisfy { $0.selected && $0.isCleanable })
        #expect(report.items.reduce(0) { $0 + $1.entries } == 2_163)
        #expect(Set(report.items.map(\.id)).count == report.items.count)
    }

    @Test func theDemoKeepsItsDatesAroundToday() throws {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 16)))
        let logs = SystemJunkReport.demo(now: now)[.logs].items

        func day(_ date: Date?) -> DateComponents {
            calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date ?? .distantPast)
        }
        // "Today, 09:12", "Yesterday", "3 days ago", "12 Dec", "2 Nov", "30 Oct", "21 Oct", "9 Oct".
        let newest = day(logs[0].modified)
        #expect(newest.year == 2026 && newest.month == 12 && newest.day == 25)
        #expect(newest.hour == 9 && newest.minute == 12)
        let days = logs.prefix(8).map { day($0.modified) }.map { "\($0.day ?? 0).\($0.month ?? 0)" }
        #expect(days == ["25.12", "24.12", "22.12", "12.12", "2.11", "30.10", "21.10", "9.10"])
        // "2 Mar 2025"
        let oldest = day(logs[0].oldest)
        #expect(oldest.year == 2025 && oldest.month == 3 && oldest.day == 2)
    }

    @Test func aReportSurvivesBeingWrittenAndReadBack() throws {
        let report = SystemJunkReport.demo()
        let data = try JSONEncoder().encode(report)
        let back = try JSONDecoder().decode(SystemJunkReport.self, from: data)
        #expect(back.totals == report.totals)
        #expect(back.items.map(\.id) == report.items.map(\.id))
        #expect(back.items.map(\.bytes) == report.items.map(\.bytes))
        #expect(back.defaultCleanRequests().count == report.defaultCleanRequests().count)
    }

    @Test func totalsFollowTheRows() {
        var report = SystemJunkReport.demo()
        let before = report.totals
        let removed = report[.logs].items[0]
        report[.logs].items.removeFirst()
        #expect(report.totals.foundBytes == before.foundBytes - removed.bytes)
        #expect(report.totals.items == before.items - 1)

        // A row that is held back counts as neither found nor safe.
        report[.browserCaches].items[0].blocked = "Google Chrome is open"
        let held = report[.browserCaches].items[0].bytes
        #expect(report.totals.foundBytes == before.foundBytes - removed.bytes - held)
        #expect(report.totals.safeBytes == report.totals.foundBytes)
        #expect(!report.defaultCleanRequests().contains { $0.id == report[.browserCaches].items[0].id })
    }

    @Test func theOldInitialiserStillWorks() {
        let report = SystemJunkReport(totals: SectionTotals(foundBytes: 5, safeBytes: 5, items: 1), headline: "x")
        #expect(report.totals.foundBytes == 5)
        #expect(report.kinds.map(\.id) == SystemJunkKindID.allCases)
        #expect(report.defaultCleanRequests().isEmpty)
    }

    // MARK: - Sizes and words

    @Test func kindSizesAddUpInGigabytes() {
        #expect(SystemJunkFormat.size(8_400_000_000) == "8.4 GB")
        #expect(SystemJunkFormat.size(500_000_000) == "0.5 GB")
        #expect(SystemJunkFormat.size(100_000_000) == "0.1 GB")
        #expect(SystemJunkFormat.size(14_000_000) == "14 MB")
        #expect(SystemJunkFormat.size(0) == "0 KB")
    }

    @Test func kindsCountInTheirOwnWords() {
        #expect(SystemJunkKindID.logs.noun(1_902) == "files")
        #expect(SystemJunkKindID.logs.noun(1) == "file")
        #expect(SystemJunkKindID.browserCaches.noun(3) == "browsers")
        #expect(SystemJunkKindID.thumbnailCaches.noun(1) == "cache")
    }

    // MARK: - Rules

    @Test func everyRuleIsForRebuildableDataAndSaysSo() {
        let rules = SystemJunkRules.fixed + [
            SystemJunkRules.sparkle(folder: "~/Library/Caches/a/org.sparkle-project.Sparkle", owners: ["a"]),
            SystemJunkRules.squirrel(folder: "~/Library/Caches/a.ShipIt", owners: ["a"]),
            SystemJunkRules.electronUpdater(folder: "~/Library/Caches/a-updater", owners: []),
            SystemJunkRules.thumbnails(path: "/private/var/folders/xx/C/com.apple.QuickLook.thumbnailcache"),
        ]
        for rule in rules {
            #expect(rule.section == .systemJunk)
            #expect(rule.selected, "\(rule.id) must be selected: it rebuilds itself")
            #expect(!rule.holdsData)
            #expect(rule.state == .safe)
            #expect(!rule.why.isEmpty && !rule.whatHappens.isEmpty)
            #expect(SystemJunkKindID(rawValue: rule.group) != nil)
            // Caches are deleted. Only Settings can send them to the Trash instead.
            #expect(rule.method != .trash)
        }
        #expect(Set(SystemJunkRules.fixed.map(\.id)).count == SystemJunkRules.fixed.count)
    }

    @Test func browserRulesNameCacheFoldersOnlyAndTheirBrowser() {
        #expect(SystemJunkRules.browsers.map(\.title) == ["Safari", "Google Chrome", "Firefox", "Microsoft Edge", "Arc", "Brave"])
        for rule in SystemJunkRules.browsers {
            #expect(!rule.requiresClosedApps.isEmpty, "\(rule.title) must be closed first")
            #expect(rule.method == .deleteContents)
            for target in rule.targets {
                guard case .path(let path) = target else {
                    Issue.record("\(rule.id) must name its folders")
                    continue
                }
                #expect(path.hasPrefix("~/Library/Caches/") || path.contains("/Data/Library/Caches/"), "\(path) is not a cache folder")
                #expect(!path.contains("Application Support"))
                #expect(!path.contains("Cookies"))
            }
        }
    }

    @Test func systemAndDeveloperCachesAreLeftOut() {
        for name in ["com.apple.nsurlsessiond", "com.apple.bird", "com.apple.Safari", "COM.APPLE.akd", "CloudKit",
                     "GeoServices", "TemporaryItems", "go-build", "CocoaPods", "ms-playwright", "ms-playwright-mcp", "rclone", "Homebrew", "deno", "pypoetry",
                     "com.apple.dt.Xcode", "JetBrains", ".DS_Store", AppInfo.bundleID] {
            #expect(SystemJunkRules.isLeftOutOfAppCaches(name), "\(name) must be left alone")
        }
        for name in ["com.spotify.client", "com.apple.helpd", "com.apple.python", "Blender", "Google", "org.swift.swiftpm", "pip"] {
            #expect(!SystemJunkRules.isLeftOutOfAppCaches(name), "\(name) is an ordinary cache")
        }
        // Inside a folder several apps share, only the Developer section's caches are left out.
        #expect(SystemJunkRules.isLeftOutOfAppCaches("AndroidStudio2025.1", inVendorFolder: true))
        #expect(!SystemJunkRules.isLeftOutOfAppCaches("Chrome-headless", inVendorFolder: true))
    }

    // MARK: - Apps and claims

    @Test func foldersAreTiedToTheAppsThatOwnThem() throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.app("Blender", bundleID: "org.blenderfoundation.blender")
        try fx.app("T3 Code", bundleID: "com.t3tools.t3code", updaterFolder: "t3code-updater")
        let apps = SystemJunkApps.installed(fx.context().env)

        #expect(apps.name("org.blenderfoundation.blender") == "Blender")
        #expect(apps.name("com.google.Chrome") == "Google Chrome")
        #expect(apps.name("com.example.unknown") == "unknown")
        #expect(apps.installedName("ORG.blenderfoundation.Blender") == "Blender")
        #expect(apps.installedName("com.example.unknown") == nil)

        // By bundle ID, by a helper's bundle ID, by the app's name, and by how it is written.
        #expect(apps.owners(ofCacheFolder: "org.blenderfoundation.blender", running: []) == ["org.blenderfoundation.blender"])
        #expect(apps.owners(ofCacheFolder: "org.blenderfoundation.blender.helper", running: []) == ["org.blenderfoundation.blender"])
        #expect(apps.owners(ofCacheFolder: "Blender", running: []) == ["org.blenderfoundation.blender"])
        #expect(apps.owners(ofCacheFolder: "com.example.unknown", running: []) == ["com.example.unknown"])
        #expect(apps.owners(ofCacheFolder: "pip", running: ["com.example.other"]).isEmpty)
        // An app that runs from somewhere else is still found by its bundle ID.
        #expect(apps.owners(ofCacheFolder: "com.example.portable.Helper", running: ["com.example.portable"]) == ["com.example.portable"])

        // A short name has to be the end of the bundle ID, not just somewhere in it.
        #expect(apps.owners(ofCacheFolder: "Zed", running: ["dev.zed.Zed", "com.example.zedboard"]) == ["dev.zed.Zed"])
        // A maker's shared folder waits for every app of that maker.
        #expect(apps.owners(ofCacheFolder: "BraveSoftware", running: ["com.brave.Browser.nightly"]) == ["com.brave.Browser.nightly"])

        #expect(apps.owners(ofUpdaterFolder: "t3code-updater", running: []) == ["com.t3tools.t3code"])
        #expect(apps.owners(ofUpdaterFolder: "@exampledesktop-updater", running: ["ai.example.desktop", "com.other.app"]) == ["ai.example.desktop"])
        #expect(apps.owners(ofUpdaterFolder: "gone-updater", running: ["com.other.app"]).isEmpty)

        #expect(SystemJunkApps.looksLikeBundleID("com.spotify.client"))
        #expect(!SystemJunkApps.looksLikeBundleID("Rowing Trainer"))
        #expect(!SystemJunkApps.looksLikeBundleID("pip"))
        #expect(!SystemJunkApps.looksLikeBundleID("node.gyp"))
    }

    @Test func appsInASuiteFolderAreFound() throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.app("Suite/Nested Example", bundleID: "com.example.nested")
        let apps = SystemJunkApps.installed(fx.context().env)
        #expect(apps.owners(ofCacheFolder: "Nested Example", running: []) == ["com.example.nested"])
    }

    @Test func whatHappensFollowsTheCacheSetting() {
        let report = SystemJunkReport.demo()
        let log = report[.logs].items[0], thumbnails = report[.thumbnailCaches].items[0]
        #expect(log.whatHappens(cachesGoTo: .delete) == "Deleted right away. Logs never go to the Trash.")
        #expect(log.whatHappens(cachesGoTo: .trash) == SystemJunkRules.trashWhatHappens)
        // What a tool clears never goes to the Trash.
        #expect(thumbnails.whatHappens(cachesGoTo: .trash) == thumbnails.whatHappens)
    }

    @Test func claimedPlacesAreCutOutOfARow() throws {
        let fx = try SystemJunkFixture()
        defer { fx.remove() }
        try fx.file("~/Library/Caches/Vendor/One/a")
        try fx.file("~/Library/Caches/Vendor/Two/deep/b")
        try fx.file("~/Library/Caches/Vendor/Two/other/c")
        try fx.file("~/Library/Caches/Plain/d")
        let claims = SystemJunkClaims([fx.url("~/Library/Caches/Vendor/Two/deep")])
        let env = fx.context().env

        #expect(claims.covers(fx.url("~/Library/Caches/Vendor/Two/deep")))
        #expect(claims.covers(fx.url("~/Library/Caches/Vendor/Two/deep/b")))
        #expect(!claims.covers(fx.url("~/Library/Caches/Vendor/Two/deeper")))
        // Mac disks ignore case, so an exclusion typed in another case still counts.
        #expect(claims.covers(fx.url("~/library/caches/vendor/two/DEEP")))
        #expect(claims.reachInto(fx.url("~/Library/Caches/Vendor")))
        #expect(!claims.reachInto(fx.url("~/Library/Caches/Plain")))

        // Untouched by a claim: the place itself. Otherwise everything around the claim.
        #expect(claims.freeParts(of: fx.url("~/Library/Caches/Plain")).map(env.display) == ["~/Library/Caches/Plain"])
        #expect(claims.freeParts(of: fx.url("~/Library/Caches/Vendor")).map(env.display) == [
            "~/Library/Caches/Vendor/One", "~/Library/Caches/Vendor/Two/other",
        ])
        #expect(claims.freeParts(of: fx.url("~/Library/Caches/Vendor/Two/deep")).isEmpty)
    }

    @Test func partsRemovedTheSameWayAreJoined() {
        func part(_ name: String, _ method: CleanMethod, apps: [String] = [], bytes: Int64) -> CleanItem {
            CleanItem(
                id: name, ruleID: "r", group: "logs", title: name, evidence: name,
                paths: [URL(fileURLWithPath: "/tmp/\(name)")], method: method, bytes: bytes, files: 1,
                requiresClosedApps: apps)
        }
        let merged = SystemJunkScanner.merged([
            part("a", .delete, bytes: 1), part("b", .deleteContents, bytes: 2), part("c", .delete, bytes: 4),
            part("d", .delete, apps: ["com.example.app"], bytes: 8),
        ], id: "fold", title: "4 smaller logs")

        #expect(merged.map(\.id) == ["fold#1", "fold#2", "fold#3"])
        #expect(merged.map(\.bytes) == [5, 2, 8])
        #expect(merged.map(\.paths.count) == [2, 1, 1])
        #expect(merged.map(\.requiresClosedApps) == [[], [], ["com.example.app"]])
        #expect(merged.allSatisfy { $0.title == "4 smaller logs" })
    }
}
