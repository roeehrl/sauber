import Foundation

/// The sample data: 58 apps using 38.3 GB, three of them unused, five with an update, five
/// leftovers. Apart from the browsers and Apple's own, the apps and their makers are invented.
/// Nothing here is read from the disk.
extension ApplicationsReport {
    public static func demo() -> ApplicationsReport {
        let scanned = demoDate
        let home = URL(fileURLWithPath: "/Users/you")
        let calendar = Calendar.current
        func ago(months: Int = 0, days: Int = 0, hours: Int = 0) -> Date {
            var c = DateComponents()
            c.month = -months
            c.day = -days
            c.hour = -hours
            return calendar.date(byAdding: c, to: scanned) ?? scanned
        }
        func appURL(_ name: String) -> URL { URL(fileURLWithPath: "/Applications/\(name).app") }
        func library(_ path: String) -> URL { home.appendingPathComponent("Library/" + path) }

        /// The usual parts of an app, sized so that they add up to `total`.
        func parts(_ name: String, _ id: String, total: Int64, store: Bool) -> [AppPart] {
            let data = total * 18 / 100, caches = total * 6 / 100, prefs: Int64 = 24_000
            let dataFolder = store ? "Containers/\(id)" : "Application Support/\(name)"
            return [
                AppPart(id: "bundle", kind: .bundle, title: "\(name).app", evidence: "/Applications",
                        paths: [appURL(name)], bytes: total - data - caches - prefs, selected: true),
                AppPart(id: store ? "container" : "support", kind: store ? .container : .support,
                        title: store ? L("App data") : L("Support files"), evidence: "~/Library/" + dataFolder,
                        paths: [library(dataFolder)], bytes: data, selected: true),
                AppPart(id: "caches", kind: .caches, title: L("Caches"), evidence: "~/Library/Caches/\(id)",
                        paths: [library("Caches/\(id)")], bytes: caches, selected: true),
                AppPart(id: "preferences", kind: .preferences, title: L("Preferences"), evidence: "~/Library/Preferences",
                        paths: [library("Preferences/\(id).plist")], bytes: prefs, selected: true),
            ]
        }

        func app(
            _ name: String, _ id: String, _ version: String, _ vendor: String, _ source: AppSource, _ bytes: Int64,
            opened: Date?, installed: Date, letters: String? = nil, unused: Bool = false, update: AppUpdateState = .upToDate,
            parts custom: [AppPart]? = nil
        ) -> InstalledApp {
            InstalledApp(
                id: appURL(name).path, name: name, bundleID: id, version: version, build: version, vendor: vendor,
                source: source, url: appURL(name), lastOpened: opened, installed: installed, isUnused: unused,
                parts: custom ?? parts(name, id, total: bytes, store: source == .appStore), update: update, letters: letters)
        }

        func update(_ name: String, _ id: String, _ from: String, _ to: String, _ channel: AppUpdate.Channel) -> AppUpdateState {
            // The App Store edition does not look for updates of other apps.
            guard Edition.current.has(.appUpdates) else { return .upToDate }
            let action: AppUpdate.Action = switch channel {
            case .sparkle: .openApp(appURL(name))
            case .appStore: .appStore(URL(fileURLWithPath: "/System/Applications/App Store.app"))
            case .homebrew: .brew("brew upgrade --cask \(id)")
            }
            return .available(AppUpdate(
                id: appURL(name).path, name: name, bundleID: id, installedVersion: from, availableVersion: to,
                channel: channel, action: action))
        }

        let reelParts = [
            AppPart(id: "bundle", kind: .bundle, title: "Homereel.app", evidence: "/Applications",
                    paths: [appURL("Homereel")], bytes: 3_800_000_000, selected: true),
            AppPart(id: "container", kind: .container, title: L("App data"), evidence: "~/Library/Containers/com.homereel.mac",
                    paths: [library("Containers/com.homereel.mac")], bytes: 412_000_000, selected: true),
            AppPart(id: "caches", kind: .caches, title: L("Caches"), evidence: "~/Library/Caches/com.homereel.mac",
                    paths: [library("Caches/com.homereel.mac")], bytes: 96_000_000, selected: true),
            AppPart(id: "preferences", kind: .preferences, title: L("Preferences"), evidence: "~/Library/Preferences",
                    paths: [library("Preferences/com.homereel.mac.plist")], bytes: 24_000, selected: true),
            AppPart(id: "yourFiles:/Users/you/Movies/Homereel Library", kind: .yourFiles, title: "Homereel Library",
                    evidence: "~/Movies", paths: [home.appendingPathComponent("Movies/Homereel Library")],
                    bytes: 2_100_000_000, selected: false),
        ]

        // The nine largest, largest first.
        var apps: [InstalledApp] = [
            app("Tidemark Video", "com.tidemark.video", "7.2", "Tidemark", .direct, 9_850_000_000,
                opened: ago(hours: 5), installed: ago(months: 20), letters: "Tv",
                update: update("Tidemark Video", "com.tidemark.video", "7.2", "7.3", .sparkle)),
            app("Homereel", "com.homereel.mac", "4.1", "Homereel", .appStore, 6_408_024_000,
                opened: ago(months: 14), installed: ago(months: 27), letters: "Hr", unused: true, parts: reelParts),
            app("Orchard Quest", "com.mosswood.orchardquest", "2.4", "Mosswood Games", .direct, 5_940_000_000,
                opened: ago(months: 13), installed: ago(months: 14), letters: "Oq", unused: true),
            app("Pixelbarn", "com.pixelbarn.photo", "3.4", "Pixelbarn", .direct, 3_349_000_000,
                opened: ago(days: 1), installed: ago(months: 11), letters: "Pb"),
            app("Low String Studio", "com.lowstring.studio", "3.2", "Low String", .appStore, 1_940_000_000,
                opened: nil, installed: ago(months: 27), letters: "Ls", unused: true),
            app("Google Chrome", "com.google.Chrome", "143.0", "Google", .direct, 1_649_000_000,
                opened: ago(hours: 1), installed: ago(months: 20), letters: "Ch"),
            app("Keynote", "com.apple.iWork.Keynote", "15.1", "Apple", .appStore, 949_000_000,
                opened: ago(months: 2), installed: ago(months: 27), letters: "Ke",
                update: update("Keynote", "com.apple.iWork.Keynote", "15.1", "15.2", .appStore)),
            app("Parley", "com.parley.chat", "26.48", "Parley", .direct, 742_000_000,
                opened: ago(hours: 3), installed: ago(months: 23), letters: "Pa"),
            app("Lumen Music", "com.lumen.music", "4.1", "Lumen", .direct, 412_000_000,
                opened: ago(hours: 4), installed: ago(months: 21), letters: "Lm"),
        ]

        // The other 49, all smaller and all opened within the last six months.
        let others: [(String, String, String, String, AppSource)] = [
            ("Almanac Calendar", "com.almanac.calendar", "5.1", "Almanac", .appStore),
            ("Bakehouse", "com.bakehouse.recipes", "2.8", "Bakehouse", .appStore),
            ("Birdwatch Log", "com.fernhill.birdwatch", "1.9", "Fernhill Software", .appStore),
            ("Bluebell Mail", "com.bluebell.mail", "6.0", "Bluebell", .direct),
            ("Bookbinder", "com.bookbinder.reader", "3.3", "Bookbinder", .direct),
            ("Budget Jar", "com.budgetjar.mac", "4.2", "Budget Jar", .appStore),
            ("Chess Garden", "com.mosswood.chessgarden", "1.6", "Mosswood Games", .appStore),
            ("Clipboard Shelf", "com.fernhill.clipshelf", "2.5", "Fernhill Software", .direct),
            ("Cloudkeep", "com.cloudkeep.sync", "9.1", "Cloudkeep", .direct),
            ("Crossword Corner", "com.mosswood.crossword", "3.0", "Mosswood Games", .appStore),
            ("Daybreak Weather", "com.daybreak.weather", "2.2", "Daybreak", .appStore),
            ("Family Tree", "com.oldoak.familytree", "8.4", "Old Oak", .direct),
            ("Firefox", "org.mozilla.firefox", "146.0", "Mozilla", .direct),
            ("Fontcase", "com.fontcase.mac", "1.4", "Fontcase", .direct),
            ("Free Video Converter", "com.freevideoconverter", "1.0", L("No one has signed it"), .direct),
            ("Guitar Tuner", "com.lowstring.tuner", "1.8", "Low String", .appStore),
            ("Hearth Recipes", "com.hearth.recipes", "2.1", "Hearth", .appStore),
            ("Inkjet Assistant", "com.brightleaf.inkjet", "7.5", "Brightleaf Printers", .direct),
            ("Inkwell Notes", "com.inkwell.notes", "5.2", "Inkwell", .direct),
            ("Jigsaw Room", "com.mosswood.jigsaw", "1.3", "Mosswood Games", .appStore),
            ("Keyring", "com.keyring.passwords", "8.11", "Keyring", .direct),
            ("Lamplight", "com.lamplight.dimmer", "1.1", "Lamplight", .appStore),
            ("Language Steps", "com.languagesteps.mac", "3.7", "Language Steps", .appStore),
            ("Letterpress Studio", "com.letterpress.studio", "4.4", "Letterpress", .direct),
            ("Meadow Timer", "com.fernhill.timer", "1.2", "Fernhill Software", .appStore),
            ("Metronome Plus", "com.lowstring.metronome", "2.0", "Low String", .appStore),
            ("Moodboard", "com.moodboard.mac", "2.6", "Moodboard", .appStore),
            ("Numbers", "com.apple.iWork.Numbers", "15.1", "Apple", .appStore),
            ("Pages", "com.apple.iWork.Pages", "15.1", "Apple", .appStore),
            ("Paperclip Scanner", "com.paperclip.scanner", "3.9", "Paperclip", .direct),
            ("Pattern Knitter", "com.woolshop.knitter", "1.5", "Wool Shop", .appStore),
            ("PDF Folder", "com.pdffolder.mac", "2.3", "Fernhill Software", .appStore),
            ("Podcast Porch", "com.podcastporch.mac", "1.7", "Podcast Porch", .appStore),
            ("Postcard Maker", "com.postcardmaker.mac", "2.9", "Letterpress", .appStore),
            ("Quiet Hours", "com.quiethours.mac", "1.0", "Lamplight", .appStore),
            ("Radio Attic", "com.radioattic.mac", "4.0", "Radio Attic", .direct),
            ("Roundtable", "com.roundtable.meet", "6.2", "Roundtable", .direct),
            ("Sheet Music Stand", "com.lowstring.stand", "2.2", "Low String", .appStore),
            ("Sketch Pad Mini", "com.sketchpadmini.mac", "1.6", "Moodboard", .appStore),
            ("Star Chart", "com.starchart.sky", "3.1", "Star Chart", .appStore),
            ("Stopwatch Bar", "com.fernhill.stopwatch", "1.3", "Fernhill Software", .direct),
            ("Study Cards", "com.studycards.mac", "2.4", "Language Steps", .appStore),
            ("Sudoku Shelf", "com.mosswood.sudoku", "2.0", "Mosswood Games", .appStore),
            ("Tax Folder", "com.taxfolder.mac", "26.1", "Budget Jar", .direct),
            ("Tidy Desktop", "com.tidydesktop.mac", "1.4", "Tidy Desktop", .appStore),
            ("Travel Journal", "com.wayfarer.journal", "2.7", "Wayfarer", .appStore),
            ("Typing Coach", "com.typingcoach.mac", "1.9", "Language Steps", .appStore),
            ("Wayfarer Maps", "com.wayfarer.maps", "5.5", "Wayfarer", .appStore),
            ("Window Snap", "com.windowsnap.mac", "0.93", "Tidy Desktop", .direct),
        ]
        let withUpdates: [String: (String, AppUpdate.Channel)] = [
            "Inkwell Notes": ("5.3", .sparkle), "Roundtable": ("6.3", .sparkle), "Pages": ("15.2", .appStore),
        ]
        for (i, (name, id, version, vendor, source)) in others.enumerated() {
            let bytes = Int64(149 - i % 10) * 1_000_000
            let state = withUpdates[name].map { update(name, id, version, $0.0, $0.1) } ?? .upToDate
            apps.append(app(
                name, id, version, vendor, source, bytes,
                opened: ago(days: 1 + (i * 7) % 150), installed: ago(months: 4 + i % 30), update: state))
        }

        func place(_ folder: String, _ name: String, _ title: String, _ bytes: Int64) -> Leftover.Place {
            Leftover.Place(url: library("\(folder)/\(name)"), title: title, evidence: "~/Library/\(folder)/\(name)", bytes: bytes)
        }
        let leftovers = [
            Leftover(id: "com.skylark.radio", name: "Skylark Radio", places: [
                place("Application Support", "com.skylark.radio", L("App data"), 1_100_000_000),
                place("Caches", "com.skylark.radio", L("Caches"), 286_000_000),
                place("Preferences", "com.skylark.radio.plist", L("Preferences"), 8_000),
            ], lastChanged: ago(months: 5)),
            Leftover(id: "com.cinder.mail", name: "Cinder Mail", places: [
                place("Caches", "com.cinder.mail", L("Caches"), 318_000_000),
                place("Saved Application State", "com.cinder.mail.savedState", L("Saved state"), 96_000),
                place("Preferences", "com.cinder.mail.plist", L("Preferences"), 12_000),
            ], lastChanged: ago(months: 9)),
            Leftover(id: "com.boxcar.sync", name: "Boxcar Sync", places: [
                place("Application Support", "com.boxcar.sync", L("App data"), 204_000_000),
                place("Preferences", "com.boxcar.sync.plist", L("Preferences"), 8_000),
            ], lastChanged: ago(months: 13)),
            Leftover(id: "com.chatterbox.calls", name: "Chatterbox", places: [
                place("Caches", "com.chatterbox.calls", L("Caches"), 88_000_000),
                place("Preferences", "com.chatterbox.calls.plist", L("Preferences"), 16_000),
            ], lastChanged: ago(months: 26)),
            Leftover(id: "com.leaflet.notes", name: "Leaflet Notes", places: [
                place("Containers", "com.leaflet.notes", L("App data"), 61_000_000),
            ], lastChanged: ago(months: 18)),
        ]

        var report = ApplicationsReport.build(apps: apps, leftovers: leftovers, scanned: scanned)
        // The stand-in icons take their four fills in turn, in the order of the list.
        for i in report.apps.indices { report.apps[i].tone = i % 4 }
        return report
    }

    /// The day the sample data is of: 26 December 2026, 09:41.
    static var demoDate: Date {
        var c = DateComponents()
        c.year = 2026
        c.month = 12
        c.day = 26
        c.hour = 9
        c.minute = 41
        return Calendar.current.date(from: c) ?? Date(timeIntervalSince1970: 1_798_278_060)
    }
}
