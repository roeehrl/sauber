import Foundation

// The sample data the mockup shows. Used by the demo, the screenshots and previews; nothing
// in here is read from the disk.

public extension SystemJunkReport {
    /// The figures in the mockup: 18.6 GB in five kinds, 2,163 items.
    static func demo() -> SystemJunkReport {
        demo(now: Date())
    }

    /// The same, with dates laid out around `now` so "Today" and "3 days ago" stay true.
    static func demo(now: Date) -> SystemJunkReport {
        let home = URL(fileURLWithPath: "/Users/you")
        let cal = Calendar.current

        func daysAgo(_ days: Int, hour: Int = 14, minute: Int = 30) -> Date {
            let day = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: now)) ?? now
            return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            cal.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? now
        }
        func url(_ path: String) -> URL {
            path.hasPrefix("~/") ? home.appendingPathComponent(String(path.dropFirst(2))) : URL(fileURLWithPath: path)
        }

        /// One sample row. `megabytes` is the size as the mockup prints it.
        func row(
            _ kind: SystemJunkKindID, _ rule: Rule, _ title: String, _ path: String, megabytes: Int64,
            files: Int, changed: Date, oldest: Date, what: String, entries: Int = 1, folded: Bool = false,
            evidence: String? = nil, method: CleanMethod = .deleteContents
        ) -> SystemJunkItem {
            let bytes = megabytes * .megabyte
            let part = CleanItem(
                id: "\(rule.id):\(title)", ruleID: rule.id, group: rule.group, title: title,
                evidence: evidence ?? path, paths: [url(path)], method: method, bytes: bytes, files: files,
                modified: changed, oldest: oldest, state: .safe, selected: true, why: rule.why,
                whatHappens: rule.whatHappens, requiresClosedApps: rule.requiresClosedApps)
            return SystemJunkItem(
                id: part.id, kind: kind, title: title, evidence: evidence ?? path, what: what, places: [url(path)],
                parts: [part], entries: entries, isFolded: folded)
        }

        let logRule = SystemJunkRules.logs
        func log(_ title: String, _ path: String, _ mb: Int64, files: Int, changed: Date, oldest: Date) -> SystemJunkItem {
            row(.logs, logRule, title, path, megabytes: mb, files: files, changed: changed, oldest: oldest,
                what: "Folder of log files")
        }
        let logs = [
            log("Rowing Trainer", "~/Library/Logs/Rowing Trainer", 7_900, files: 14,
                changed: daysAgo(0, hour: 9, minute: 12), oldest: date(2025, 3, 2)),
            log("CoreSimulator", "~/Library/Logs/CoreSimulator", 212, files: 386,
                changed: daysAgo(1), oldest: date(2025, 9, 14)),
            log("DiagnosticReports", "~/Library/Logs/DiagnosticReports", 96, files: 241,
                changed: daysAgo(3), oldest: date(2025, 6, 30)),
            log("Homebrew", "~/Library/Logs/Homebrew", 61, files: 118,
                changed: daysAgo(13), oldest: date(2025, 1, 19)),
            log("JetBrains", "~/Library/Logs/JetBrains", 48, files: 72,
                changed: daysAgo(53), oldest: date(2025, 4, 8)),
            log("Google", "~/Library/Logs/Google", 41, files: 57,
                changed: daysAgo(56), oldest: date(2025, 2, 11)),
            log("Seat Planner", "~/Library/Logs/Seat Planner", 17, files: 9,
                changed: daysAgo(65), oldest: date(2025, 8, 3)),
            log("com.apple.xcode", "~/Library/Logs/com.apple.dt.Xcode", 11, files: 6,
                changed: daysAgo(77), oldest: date(2025, 5, 22)),
            row(.logs, logRule, "1,894 smaller logs", "~/Library/Logs", megabytes: 14, files: 2_310,
                changed: daysAgo(0, hour: 8, minute: 40), oldest: date(2024, 11, 6),
                what: "1,894 small log files and folders", entries: 1_894, folded: true,
                evidence: "~/Library/Logs and /Library/Logs"),
        ]

        let cacheRule = SystemJunkRules.appCaches
        func cache(_ title: String, _ path: String, _ mb: Int64, files: Int, changed: Date, oldest: Date) -> SystemJunkItem {
            row(.appCaches, cacheRule, title, path, megabytes: mb, files: files, changed: changed, oldest: oldest,
                what: "Cache folder")
        }
        let caches = [
            cache("Spotify", "~/Library/Caches/com.spotify.client", 2_100, files: 4_812,
                  changed: daysAgo(1), oldest: date(2025, 2, 3)),
            cache("Slack", "~/Library/Caches/com.tinyspeck.slackmacgap", 1_200, files: 2_946,
                  changed: daysAgo(2), oldest: date(2025, 4, 17)),
            cache("Rowing Trainer", "~/Library/Caches/Rowing Trainer", 870, files: 1_204,
                  changed: daysAgo(4), oldest: date(2025, 3, 2)),
            cache("Figma", "~/Library/Caches/com.figma.Desktop", 640, files: 1_530,
                  changed: daysAgo(6), oldest: date(2025, 7, 21)),
            cache("zoom.us", "~/Library/Caches/us.zoom.xos", 410, files: 388,
                  changed: daysAgo(13), oldest: date(2025, 5, 9)),
            cache("WhatsApp", "~/Library/Caches/net.whatsapp.WhatsApp", 290, files: 2_071,
                  changed: daysAgo(15), oldest: date(2025, 9, 28)),
            cache("ChatGPT", "~/Library/Caches/com.openai.chat", 180, files: 644,
                  changed: daysAgo(22), oldest: date(2025, 10, 12)),
            cache("Seat Planner", "~/Library/Caches/Seat Planner", 94, files: 212,
                  changed: daysAgo(65), oldest: date(2025, 8, 3)),
            row(.appCaches, cacheRule, "237 smaller caches", "~/Library/Caches", megabytes: 116, files: 3_402,
                changed: daysAgo(0, hour: 8, minute: 55), oldest: date(2024, 10, 1),
                what: "237 small cache folders and files", entries: 237, folded: true),
        ]

        func updater(_ rule: Rule, _ title: String, _ path: String, _ mb: Int64, files: Int, changed: Date, oldest: Date, what: String) -> SystemJunkItem {
            row(.updaterLeftovers, rule, title, path, megabytes: mb, files: files, changed: changed, oldest: oldest,
                what: what, method: .delete)
        }
        let updaters = [
            row(.updaterLeftovers, SystemJunkRules.homebrewDownloads, "Homebrew downloads",
                "~/Library/Caches/Homebrew/downloads", megabytes: 1_310, files: 164, changed: daysAgo(2),
                oldest: date(2025, 6, 4), what: "Downloaded package archives"),
            updater(SystemJunkRules.sparkle(folder: "~/Library/Caches/com.openai.chat/org.sparkle-project.Sparkle", owners: ["com.openai.chat"]),
                    "ChatGPT", "~/Library/Caches/com.openai.chat/org.sparkle-project.Sparkle", 420, files: 3,
                    changed: daysAgo(5), oldest: date(2026, 11, 2), what: "Sparkle update files"),
            updater(SystemJunkRules.squirrel(folder: "~/Library/Caches/com.tinyspeck.slackmacgap.ShipIt", owners: ["com.tinyspeck.slackmacgap"]),
                    "Slack", "~/Library/Caches/com.tinyspeck.slackmacgap.ShipIt", 260, files: 5,
                    changed: daysAgo(9), oldest: date(2026, 10, 14), what: "Staged update"),
            updater(SystemJunkRules.electronUpdater(folder: "~/Library/Caches/rowing-trainer-updater", owners: []),
                    "Rowing Trainer", "~/Library/Caches/rowing-trainer-updater", 150, files: 2,
                    changed: daysAgo(13), oldest: date(2026, 12, 12), what: "Downloaded update"),
            updater(SystemJunkRules.sparkle(folder: "~/Library/Caches/eu.exelban.Stats/org.sparkle-project.Sparkle", owners: ["eu.exelban.Stats"]),
                    "Stats", "~/Library/Caches/eu.exelban.Stats/org.sparkle-project.Sparkle", 46, files: 2,
                    changed: daysAgo(20), oldest: date(2026, 9, 30), what: "Sparkle update files"),
            row(.updaterLeftovers, SystemJunkRules.homebrewDownloads, "7 smaller items", "~/Library/Caches",
                megabytes: 14, files: 19, changed: daysAgo(30), oldest: date(2025, 12, 1),
                what: "7 small updater folders", entries: 7, folded: true, method: .delete),
        ]

        func browser(_ id: String, _ path: String, _ mb: Int64, files: Int, changed: Date, oldest: Date) -> SystemJunkItem {
            let rule = SystemJunkRules.browsers.first { $0.id == id } ?? SystemJunkRules.browsers[0]
            return row(.browserCaches, rule, rule.title, path, megabytes: mb, files: files, changed: changed,
                       oldest: oldest, what: "Browser cache")
        }
        let browsers = [
            browser("junk.browser.chrome", "~/Library/Caches/Google/Chrome", 940, files: 6_208,
                    changed: daysAgo(0, hour: 8, minute: 20), oldest: date(2025, 11, 20)),
            browser("junk.browser.safari", "~/Library/Caches/com.apple.Safari", 520, files: 3_114,
                    changed: daysAgo(1), oldest: date(2025, 12, 5)),
            browser("junk.browser.firefox", "~/Library/Caches/Firefox", 140, files: 1_876,
                    changed: daysAgo(41), oldest: date(2025, 7, 7)),
        ]

        let thumbnailPath = "/private/var/folders/zz/sample/C/com.apple.quicklook.ThumbnailsAgent/com.apple.QuickLook.thumbnailcache"
        let thumbnailRule = SystemJunkRules.thumbnails(path: thumbnailPath)
        let thumbnails = [
            row(.thumbnailCaches, thumbnailRule, thumbnailRule.title, thumbnailPath, megabytes: 500, files: 4,
                changed: daysAgo(0, hour: 9, minute: 5), oldest: date(2025, 1, 6), what: "Quick Look thumbnail cache",
                evidence: thumbnailRule.method.commandLine, method: thumbnailRule.method),
        ]

        return SystemJunkReport(
            kinds: [
                SystemJunkKind(id: .logs, items: logs),
                SystemJunkKind(id: .appCaches, items: caches),
                SystemJunkKind(id: .updaterLeftovers, items: updaters),
                SystemJunkKind(id: .browserCaches, items: browsers),
                SystemJunkKind(id: .thumbnailCaches, items: thumbnails),
            ],
            leftAlone: SystemJunkRules.leftAlone,
            trashBytes: 500 * .megabyte)
    }
}
