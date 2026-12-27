import Foundation

// The sample data: an ordinary Mac with invented apps. Used by the demo, the pictures and
// previews; nothing in here is read from the disk.

public extension SystemJunkReport {
    /// 28.4 GB in five kinds, 2,163 items.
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

        /// One sample row. `megabytes` is the size as the screen prints it.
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
                what: L("Folder of log files"))
        }
        let everyones = Edition.current.has(.helper)
        let logs = [
            log("Cloudkeep", "~/Library/Logs/Cloudkeep", 1_900, files: 14,
                changed: daysAgo(0, hour: 9, minute: 12), oldest: date(2025, 3, 2)),
            log("DiagnosticReports", "~/Library/Logs/DiagnosticReports", 214, files: 386,
                changed: daysAgo(1), oldest: date(2025, 9, 14)),
            log("Parley", "~/Library/Logs/Parley", 96, files: 241,
                changed: daysAgo(3), oldest: date(2025, 6, 30)),
            log("Pixelbarn", "~/Library/Logs/Pixelbarn", 61, files: 118,
                changed: daysAgo(13), oldest: date(2025, 1, 19)),
            log("Tidemark Video", "~/Library/Logs/Tidemark Video", 48, files: 72,
                changed: daysAgo(53), oldest: date(2025, 4, 8)),
            log("Google", "~/Library/Logs/Google", 31, files: 57,
                changed: daysAgo(56), oldest: date(2025, 2, 11)),
            log("Lumen Music", "~/Library/Logs/Lumen Music", 17, files: 9,
                changed: daysAgo(65), oldest: date(2025, 8, 3)),
            log("Free Video Converter", "~/Library/Logs/Free Video Converter", 11, files: 6,
                changed: daysAgo(77), oldest: date(2025, 5, 22)),
            row(.logs, logRule, SystemJunkRules.smaller(.logs, count: 1_894), "~/Library/Logs", megabytes: 22, files: 2_310,
                changed: daysAgo(0, hour: 8, minute: 40), oldest: date(2024, 11, 6),
                what: SystemJunkRules.smallThings(.logs, count: 1_894), entries: 1_894, folded: true,
                // The logs of the whole Mac are out of reach for the App Store edition.
                evidence: everyones ? L("~/Library/Logs and /Library/Logs") : "~/Library/Logs"),
        ]

        let cacheRule = SystemJunkRules.appCaches
        func cache(_ title: String, _ path: String, _ mb: Int64, files: Int, changed: Date, oldest: Date) -> SystemJunkItem {
            row(.appCaches, cacheRule, title, path, megabytes: mb, files: files, changed: changed, oldest: oldest,
                what: L("Cache folder"))
        }
        let caches = [
            cache("Lumen Music", "~/Library/Caches/com.lumen.music", 6_600, files: 4_812,
                  changed: daysAgo(1), oldest: date(2025, 2, 3)),
            cache("Tidemark Video", "~/Library/Caches/com.tidemark.video", 3_800, files: 2_946,
                  changed: daysAgo(2), oldest: date(2025, 4, 17)),
            cache("Parley", "~/Library/Caches/com.parley.chat", 2_400, files: 1_204,
                  changed: daysAgo(4), oldest: date(2025, 3, 2)),
            cache("Pixelbarn", "~/Library/Caches/com.pixelbarn.photo", 1_100, files: 1_530,
                  changed: daysAgo(6), oldest: date(2025, 7, 21)),
            cache("Roundtable", "~/Library/Caches/com.roundtable.meet", 610, files: 388,
                  changed: daysAgo(13), oldest: date(2025, 5, 9)),
            cache("Orchard Quest", "~/Library/Caches/com.mosswood.orchardquest", 420, files: 2_071,
                  changed: daysAgo(15), oldest: date(2025, 9, 28)),
            cache("Inkwell Notes", "~/Library/Caches/com.inkwell.notes", 190, files: 644,
                  changed: daysAgo(22), oldest: date(2025, 10, 12)),
            cache("Wayfarer Maps", "~/Library/Caches/com.wayfarer.maps", 96, files: 212,
                  changed: daysAgo(65), oldest: date(2025, 8, 3)),
            row(.appCaches, cacheRule, SystemJunkRules.smaller(.appCaches, count: 237), "~/Library/Caches", megabytes: 184, files: 3_402,
                changed: daysAgo(0, hour: 8, minute: 55), oldest: date(2024, 10, 1),
                what: SystemJunkRules.smallThings(.appCaches, count: 237), entries: 237, folded: true),
        ]

        func updater(_ rule: Rule, _ title: String, _ path: String, _ mb: Int64, files: Int, changed: Date, oldest: Date, what: String) -> SystemJunkItem {
            row(.updaterLeftovers, rule, title, path, megabytes: mb, files: files, changed: changed, oldest: oldest,
                what: what)
        }
        let updaters = [
            updater(SystemJunkRules.electronUpdater(folder: "~/Library/Caches/tidemark-video-updater", owners: []),
                    "Tidemark Video", "~/Library/Caches/tidemark-video-updater", 2_900, files: 2,
                    changed: daysAgo(2), oldest: date(2026, 6, 4), what: L("Downloaded update")),
            updater(SystemJunkRules.sparkle(folder: "~/Library/Caches/com.pixelbarn.photo/org.sparkle-project.Sparkle", owners: ["com.pixelbarn.photo"]),
                    "Pixelbarn", "~/Library/Caches/com.pixelbarn.photo/org.sparkle-project.Sparkle", 1_250, files: 3,
                    changed: daysAgo(5), oldest: date(2026, 11, 2), what: L("Sparkle update files")),
            updater(SystemJunkRules.squirrel(folder: "~/Library/Caches/com.parley.chat.ShipIt", owners: ["com.parley.chat"]),
                    "Parley", "~/Library/Caches/com.parley.chat.ShipIt", 640, files: 5,
                    changed: daysAgo(9), oldest: date(2026, 10, 14), what: L("Staged update")),
            updater(SystemJunkRules.electronUpdater(folder: "~/Library/Caches/lumen-music-updater", owners: []),
                    "Lumen Music", "~/Library/Caches/lumen-music-updater", 290, files: 2,
                    changed: daysAgo(13), oldest: date(2026, 12, 12), what: L("Downloaded update")),
            updater(SystemJunkRules.sparkle(folder: "~/Library/Caches/com.roundtable.meet/org.sparkle-project.Sparkle", owners: ["com.roundtable.meet"]),
                    "Roundtable", "~/Library/Caches/com.roundtable.meet/org.sparkle-project.Sparkle", 98, files: 2,
                    changed: daysAgo(20), oldest: date(2026, 9, 30), what: L("Sparkle update files")),
            row(.updaterLeftovers, SystemJunkRules.electronUpdater(folder: "~/Library/Caches", owners: []), SystemJunkRules.smaller(.updaterLeftovers, count: 7), "~/Library/Caches",
                megabytes: 22, files: 19, changed: daysAgo(30), oldest: date(2025, 12, 1),
                what: SystemJunkRules.smallThings(.updaterLeftovers, count: 7), entries: 7, folded: true),
        ]

        func browser(_ id: String, _ path: String, _ mb: Int64, files: Int, changed: Date, oldest: Date) -> SystemJunkItem {
            let rule = SystemJunkRules.browsers.first { $0.id == id } ?? SystemJunkRules.browsers[0]
            return row(.browserCaches, rule, rule.title, path, megabytes: mb, files: files, changed: changed,
                       oldest: oldest, what: L("Browser cache"))
        }
        let browsers = [
            browser("junk.browser.chrome", "~/Library/Caches/Google/Chrome", 2_600, files: 6_208,
                    changed: daysAgo(0, hour: 8, minute: 20), oldest: date(2025, 11, 20)),
            browser("junk.browser.safari", "~/Library/Caches/com.apple.Safari", 1_700, files: 3_114,
                    changed: daysAgo(1), oldest: date(2025, 12, 5)),
            browser("junk.browser.firefox", "~/Library/Caches/Firefox", 400, files: 1_876,
                    changed: daysAgo(41), oldest: date(2025, 7, 7)),
        ]

        let thumbnailPath = "/private/var/folders/zz/sample/C/com.apple.quicklook.ThumbnailsAgent/com.apple.QuickLook.thumbnailcache"
        let thumbnailRule = SystemJunkRules.thumbnails(path: thumbnailPath)
        let thumbnails = [
            row(.thumbnailCaches, thumbnailRule, thumbnailRule.title, thumbnailPath, megabytes: 700, files: 4,
                changed: daysAgo(0, hour: 9, minute: 5), oldest: date(2025, 1, 6), what: L("Quick Look thumbnail cache"),
                evidence: thumbnailRule.method.commandLine, method: thumbnailRule.method),
        ]

        return SystemJunkReport(
            kinds: [
                SystemJunkKind(id: .logs, items: logs),
                SystemJunkKind(id: .appCaches, items: caches),
                SystemJunkKind(id: .updaterLeftovers, items: updaters),
                SystemJunkKind(id: .browserCaches, items: browsers),
                // Clearing thumbnails takes a tool of macOS, which the App Store edition may not start.
                SystemJunkKind(id: .thumbnailCaches, items: Edition.current.has(.tools) ? thumbnails : []),
            ],
            leftAlone: SystemJunkRules.leftAlone,
            trashBytes: 500 * .megabyte)
    }
}
