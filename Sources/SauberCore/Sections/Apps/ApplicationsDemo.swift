import Foundation

/// The sample data: 58 apps using 38.3 GB, three of them unused, five with an update, five
/// leftovers. The ones at the top are apps many Macs have, so that the list looks like a real one;
/// the others and their makers are invented, and so is every size, date and version.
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

        let movieParts = [
            AppPart(id: "bundle", kind: .bundle, title: "iMovie.app", evidence: "/Applications",
                    paths: [appURL("iMovie")], bytes: 3_800_000_000, selected: true),
            AppPart(id: "container", kind: .container, title: L("App data"), evidence: "~/Library/Containers/com.apple.iMovieApp",
                    paths: [library("Containers/com.apple.iMovieApp")], bytes: 412_000_000, selected: true),
            AppPart(id: "caches", kind: .caches, title: L("Caches"), evidence: "~/Library/Caches/com.apple.iMovieApp",
                    paths: [library("Caches/com.apple.iMovieApp")], bytes: 96_000_000, selected: true),
            AppPart(id: "preferences", kind: .preferences, title: L("Preferences"), evidence: "~/Library/Preferences",
                    paths: [library("Preferences/com.apple.iMovieApp.plist")], bytes: 24_000, selected: true),
            AppPart(id: "yourFiles:/Users/you/Movies/iMovie Library.imovielibrary", kind: .yourFiles, title: "iMovie Library",
                    evidence: "~/Movies", paths: [home.appendingPathComponent("Movies/iMovie Library.imovielibrary")],
                    bytes: 2_100_000_000, selected: false),
        ]
        // Years of pictures and videos in chats: most of it is data, not the app.
        let chatParts = [
            AppPart(id: "bundle", kind: .bundle, title: "WhatsApp.app", evidence: "/Applications",
                    paths: [appURL("WhatsApp")], bytes: 389_976_000, selected: true),
            AppPart(id: "container", kind: .container, title: L("App data"), evidence: "~/Library/Containers/net.whatsapp.WhatsApp",
                    paths: [library("Containers/net.whatsapp.WhatsApp")], bytes: 9_100_000_000, selected: true),
            AppPart(id: "caches", kind: .caches, title: L("Caches"), evidence: "~/Library/Caches/net.whatsapp.WhatsApp",
                    paths: [library("Caches/net.whatsapp.WhatsApp")], bytes: 360_000_000, selected: true),
            AppPart(id: "preferences", kind: .preferences, title: L("Preferences"), evidence: "~/Library/Preferences",
                    paths: [library("Preferences/net.whatsapp.WhatsApp.plist")], bytes: 24_000, selected: true),
        ]

        // The nine largest, largest first.
        var apps: [InstalledApp] = [
            app("WhatsApp", "net.whatsapp.WhatsApp", "26.48", "WhatsApp", .appStore, 9_850_000_000,
                opened: ago(hours: 3), installed: ago(months: 20), letters: "Wa",
                update: update("WhatsApp", "net.whatsapp.WhatsApp", "26.48", "26.49", .appStore), parts: chatParts),
            app("iMovie", "com.apple.iMovieApp", "10.4", "Apple", .appStore, 6_408_024_000,
                opened: ago(months: 14), installed: ago(months: 27), letters: "iM", unused: true, parts: movieParts),
            app("GarageBand", "com.apple.garageband10", "10.4", "Apple", .appStore, 5_940_000_000,
                opened: ago(months: 13), installed: ago(months: 27), letters: "Gb", unused: true),
            app("Google Chrome", "com.google.Chrome", "159.0", "Google", .direct, 3_349_000_000,
                opened: ago(hours: 1), installed: ago(months: 20), letters: "Ch"),
            app("Blender", "org.blenderfoundation.blender", "5.3", "Blender Foundation", .direct, 1_940_000_000,
                opened: nil, installed: ago(months: 11), letters: "Bl", unused: true),
            app("Keynote", "com.apple.Keynote", "15.2", "Apple", .appStore, 1_649_000_000,
                opened: ago(months: 2), installed: ago(months: 27), letters: "Ke",
                update: update("Keynote", "com.apple.Keynote", "15.2", "15.3", .appStore)),
            app("Pages", "com.apple.Pages", "15.2", "Apple", .appStore, 949_000_000,
                opened: ago(days: 1), installed: ago(months: 27), letters: "Pg",
                update: update("Pages", "com.apple.Pages", "15.2", "15.3", .appStore)),
            app("Numbers", "com.apple.Numbers", "15.3", "Apple", .appStore, 742_000_000,
                opened: ago(days: 6), installed: ago(months: 27), letters: "Nu"),
            app("Windows App", "com.microsoft.rdc.macos", "11.4", "Microsoft", .direct, 412_000_000,
                opened: ago(months: 1), installed: ago(months: 9), letters: "Wi"),
        ]

        // The other 49, all smaller and all opened within the last six months. The first
        // three are real ones too, and the largest of them.
        let others: [(String, String, String, String, AppSource)] = [
            ("Stats", "eu.exelban.Stats", "3.1", "Serhiy Mytrovtsiy", .direct),
            ("Rectangle", "com.knollsoft.Rectangle", "2.0", "Ryan Hanson", .direct),
            ("LD Manager", "io.github.roeehrl.ldmanager", "0.1.5", "Codonic", .direct),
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
            ("Lumen Music", "com.lumen.music", "4.1", "Lumen", .direct),
            ("Meadow Timer", "com.fernhill.timer", "1.2", "Fernhill Software", .appStore),
            ("Metronome Plus", "com.lowstring.metronome", "2.0", "Low String", .appStore),
            ("Orchard Quest", "com.mosswood.orchardquest", "2.4", "Mosswood Games", .direct),
            ("Paperclip Scanner", "com.paperclip.scanner", "3.9", "Paperclip", .direct),
            ("Parley", "com.parley.chat", "26.4", "Parley", .direct),
            ("Pattern Knitter", "com.woolshop.knitter", "1.5", "Wool Shop", .appStore),
            ("PDF Folder", "com.pdffolder.mac", "2.3", "Fernhill Software", .appStore),
            ("Pixelbarn", "com.pixelbarn.photo", "3.4", "Pixelbarn", .direct),
            ("Podcast Porch", "com.podcastporch.mac", "1.7", "Podcast Porch", .appStore),
            ("Postcard Maker", "com.postcardmaker.mac", "2.9", "Letterpress", .appStore),
            ("Radio Attic", "com.radioattic.mac", "4.0", "Radio Attic", .direct),
            ("Roundtable", "com.roundtable.meet", "6.2", "Roundtable", .direct),
            ("Sheet Music Stand", "com.lowstring.stand", "2.2", "Low String", .appStore),
            ("Star Chart", "com.starchart.sky", "3.1", "Star Chart", .appStore),
            ("Sudoku Shelf", "com.mosswood.sudoku", "2.0", "Mosswood Games", .appStore),
            ("Tax Folder", "com.taxfolder.mac", "26.1", "Budget Jar", .direct),
            ("Tidemark Video", "com.tidemark.video", "7.2", "Tidemark", .direct),
            ("Travel Journal", "com.wayfarer.journal", "2.7", "Wayfarer", .appStore),
            ("Trip Ledger", "com.wayfarer.ledger", "1.2", "Wayfarer", .appStore),
            ("Wayfarer Maps", "com.wayfarer.maps", "5.5", "Wayfarer", .appStore),
            ("Wool Counter", "com.woolshop.counter", "1.1", "Wool Shop", .appStore),
        ]
        let withUpdates: [String: (String, AppUpdate.Channel)] = [
            "Inkwell Notes": ("5.3", .sparkle), "Roundtable": ("6.3", .sparkle),
        ]
        for (i, (name, id, version, vendor, source)) in others.enumerated() {
            let bytes = Int64(i < 3 ? 152 - i : 149 - i % 10) * 1_000_000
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
