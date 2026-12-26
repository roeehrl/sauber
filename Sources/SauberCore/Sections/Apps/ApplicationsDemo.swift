import Foundation

/// The sample data of the mockup: 64 apps using 96.2 GB, two of them unused, six with an
/// update, five leftovers. Nothing here is read from the disk.
extension ApplicationsReport {
    /// The figures in the mockups.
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
                        title: store ? "App data" : "Support files", evidence: "~/Library/" + dataFolder,
                        paths: [library(dataFolder)], bytes: data, selected: true),
                AppPart(id: "caches", kind: .caches, title: "Caches", evidence: "~/Library/Caches/\(id)",
                        paths: [library("Caches/\(id)")], bytes: caches, selected: true),
                AppPart(id: "preferences", kind: .preferences, title: "Preferences", evidence: "~/Library/Preferences",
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

        func update(_ name: String, _ id: String, _ from: String, _ to: String, _ channel: AppUpdate.Channel, cask: String = "") -> AppUpdateState {
            let action: AppUpdate.Action = switch channel {
            case .sparkle: .openApp(appURL(name))
            case .appStore: .appStore(URL(fileURLWithPath: "/System/Applications/App Store.app"))
            case .homebrew: .brew("brew upgrade --cask \(cask)")
            }
            return .available(AppUpdate(
                id: appURL(name).path, name: name, bundleID: id, installedVersion: from, availableVersion: to,
                channel: channel, action: action))
        }

        let iMovieParts = [
            AppPart(id: "bundle", kind: .bundle, title: "iMovie.app", evidence: "/Applications",
                    paths: [appURL("iMovie")], bytes: 3_800_000_000, selected: true),
            AppPart(id: "container", kind: .container, title: "App data", evidence: "~/Library/Containers/com.apple.iMovieApp",
                    paths: [library("Containers/com.apple.iMovieApp")], bytes: 412_000_000, selected: true),
            AppPart(id: "caches", kind: .caches, title: "Caches", evidence: "~/Library/Caches/com.apple.iMovieApp",
                    paths: [library("Caches/com.apple.iMovieApp")], bytes: 96_000_000, selected: true),
            AppPart(id: "preferences", kind: .preferences, title: "Preferences", evidence: "~/Library/Preferences",
                    paths: [library("Preferences/com.apple.iMovieApp.plist")], bytes: 24_000, selected: true),
            AppPart(id: "yourFiles:/Users/you/Movies/iMovie Library.imovielibrary", kind: .yourFiles, title: "iMovie Library",
                    evidence: "~/Movies", paths: [home.appendingPathComponent("Movies/iMovie Library.imovielibrary")],
                    bytes: 2_100_000_000, selected: false),
        ]

        // The nine apps the mockup shows, largest first.
        var apps: [InstalledApp] = [
            app("Xcode", "com.apple.dt.Xcode", "27.2", "Apple", .appStore, 70_349_000_000,
                opened: ago(hours: 2), installed: ago(months: 3), letters: "Xc"),
            app("iMovie", "com.apple.iMovieApp", "10.5", "Apple", .appStore, 6_408_024_000,
                opened: ago(months: 14), installed: ago(months: 27), letters: "iM", unused: true, parts: iMovieParts),
            app("Google Chrome", "com.google.Chrome", "143.0", "Google", .homebrew, 3_349_000_000,
                opened: ago(hours: 1), installed: ago(months: 20), letters: "Ch",
                update: update("Google Chrome", "com.google.Chrome", "143.0", "144.0", .homebrew, cask: "google-chrome")),
            app("ChatGPT", "com.openai.chat", "1.2026.340", "OpenAI", .direct, 2_149_000_000,
                opened: ago(days: 1), installed: ago(months: 11), letters: "Cg"),
            app("GarageBand", "com.apple.garageband10", "10.5", "Apple", .appStore, 1_940_000_000,
                opened: nil, installed: ago(months: 27), letters: "Gb", unused: true),
            app("Blender", "org.blenderfoundation.blender", "5.0", "Blender Foundation", .homebrew, 1_649_000_000,
                opened: ago(days: 21), installed: ago(months: 8), letters: "Bl",
                update: update("Blender", "org.blenderfoundation.blender", "5.0", "5.1", .homebrew, cask: "blender")),
            app("WhatsApp", "net.whatsapp.WhatsApp", "26.48", "WhatsApp", .appStore, 1_249_000_000,
                opened: ago(hours: 3), installed: ago(months: 23), letters: "Wa"),
            app("Keynote", "com.apple.iWork.Keynote", "15.1", "Apple", .appStore, 949_000_000,
                opened: ago(months: 2), installed: ago(months: 27), letters: "Ke",
                update: update("Keynote", "com.apple.iWork.Keynote", "15.1", "15.2", .appStore)),
            app("Stats", "eu.exelban.Stats", "3.1", "Serhiy Mytrovtsiy", .direct, 149_900_000,
                opened: ago(hours: 4), installed: ago(months: 21), letters: "St"),
        ]

        // The other 55, all smaller than Stats and all opened within the last six months.
        let others: [(String, String, String, String, AppSource)] = [
            ("1Password", "com.1password.1password", "8.11", "AgileBits", .direct),
            ("Affinity Photo 2", "com.seriflabs.affinityphoto2", "2.6", "Serif", .appStore),
            ("Alfred", "com.runningwithcrayons.Alfred", "5.7", "Running with Crayons", .direct),
            ("Arc", "company.thebrowser.Browser", "1.92", "The Browser Company", .direct),
            ("Audacity", "org.audacityteam.audacity", "3.7", "Muse Group", .homebrew),
            ("BBEdit", "com.barebones.bbedit", "15.5", "Bare Bones Software", .direct),
            ("Bear", "net.shinyfrog.bear", "2.4", "Shiny Frog", .appStore),
            ("Calibre", "net.kovidgoyal.calibre", "8.2", "Kovid Goyal", .homebrew),
            ("CotEditor", "com.coteditor.CotEditor", "6.0", "Mineko Imanishi", .appStore),
            ("Cyberduck", "ch.sudo.cyberduck", "9.1", "iterate", .direct),
            ("Discord", "com.hnc.Discord", "0.0.340", "Discord", .direct),
            ("Docker", "com.docker.docker", "4.52", "Docker", .direct),
            ("Figma", "com.figma.Desktop", "125.3", "Figma", .direct),
            ("Fork", "com.DanPristupov.Fork", "2.52", "Danil Pristupov", .direct),
            ("GIMP", "org.gimp.gimp-3.0", "3.0", "The GIMP Team", .homebrew),
            ("GitHub Desktop", "com.github.GitHubClient", "3.5", "GitHub", .direct),
            ("HandBrake", "fr.handbrake.HandBrake", "1.10", "HandBrake Team", .homebrew),
            ("IINA", "com.colliderli.iina", "1.4", "Collider", .homebrew),
            ("Inkscape", "org.inkscape.Inkscape", "1.4", "Inkscape", .homebrew),
            ("iTerm", "com.googlecode.iterm2", "3.7", "George Nachman", .direct),
            ("Karabiner-Elements", "org.pqrs.Karabiner-Elements.Settings", "15.5", "Fumihiko Takayama", .direct),
            ("Keka", "com.aone.keka", "1.5", "Jorge Garcia Armero", .appStore),
            ("LibreOffice", "org.libreoffice.script", "25.8", "The Document Foundation", .direct),
            ("Linear", "com.linear", "1.28", "Linear Orbit", .direct),
            ("Logi Options+", "com.logi.optionsplus", "1.94", "Logitech", .direct),
            ("Maccy", "org.p0deje.Maccy", "2.5", "Alex Rodionov", .homebrew),
            ("Microsoft Excel", "com.microsoft.Excel", "16.104", "Microsoft", .appStore),
            ("Microsoft Word", "com.microsoft.Word", "16.104", "Microsoft", .appStore),
            ("MonitorControl", "app.monitorcontrol.MonitorControl", "4.3", "MonitorControl", .homebrew),
            ("Notion", "notion.id", "5.2", "Notion Labs", .direct),
            ("Numbers", "com.apple.iWork.Numbers", "15.1", "Apple", .appStore),
            ("OBS", "com.obsproject.obs-studio", "32.0", "OBS Project", .direct),
            ("Obsidian", "md.obsidian", "1.10", "Dynalist", .direct),
            ("OrbStack", "dev.kdrag0n.MacVirt", "2.1", "Orbital Labs", .homebrew),
            ("Pages", "com.apple.iWork.Pages", "15.1", "Apple", .appStore),
            ("Pixelmator Pro", "com.pixelmatorteam.pixelmator.x", "4.1", "Apple", .appStore),
            ("Postico", "at.eggerapps.Postico", "2.3", "Jakob Egger", .direct),
            ("Proxyman", "com.proxyman.NSProxy", "5.26", "Proxyman", .direct),
            ("Raycast", "com.raycast.macos", "1.104", "Raycast Technologies", .direct),
            ("Rectangle", "com.knollsoft.Rectangle", "0.93", "Ryan Hanson", .direct),
            ("Rowing Trainer", "com.northfield.RowingTrainer", "1.8", "Northfield Software", .direct),
            ("Seat Planner", "com.northfield.SeatPlanner", "2.3", "Northfield Software", .direct),
            ("Signal", "org.whispersystems.signal-desktop", "7.80", "Signal Messenger", .direct),
            ("Sketch", "com.bohemiancoding.sketch3", "2026.1", "Sketch", .direct),
            ("Slack", "com.tinyspeck.slackmacgap", "4.47", "Slack Technologies", .appStore),
            ("Sublime Text", "com.sublimetext.4", "4.2", "Sublime HQ", .direct),
            ("TablePlus", "com.tinyapp.TablePlus", "6.7", "TablePlus", .direct),
            ("Tailscale", "io.tailscale.ipn.macos", "1.92", "Tailscale", .appStore),
            ("Telegram", "ru.keepcoder.Telegram", "12.3", "Telegram", .appStore),
            ("TestFlight", "com.apple.TestFlight", "4.1", "Apple", .appStore),
            ("Tot", "com.iconfactory.Tot", "1.6", "The Iconfactory", .appStore),
            ("Transmit", "com.panic.Transmit", "5.11", "Panic", .direct),
            ("UTM", "com.utmapp.UTM", "4.7", "Turing Software", .homebrew),
            ("Visual Studio Code", "com.microsoft.VSCode", "1.107", "Microsoft", .direct),
            ("Zed", "dev.zed.Zed", "0.215", "Zed Industries", .direct),
        ]
        let withUpdates: [String: (String, AppUpdate.Channel)] = [
            "iTerm": ("3.8", .sparkle), "Rectangle": ("0.94", .sparkle), "Pages": ("15.2", .appStore),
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
            Leftover(id: "com.spotify.client", name: "Spotify", places: [
                place("Application Support", "com.spotify.client", "App data", 1_100_000_000),
                place("Caches", "com.spotify.client", "Caches", 286_000_000),
                place("Preferences", "com.spotify.client.plist", "Preferences", 8_000),
            ], lastChanged: ago(months: 5)),
            Leftover(id: "org.mozilla.firefox", name: "Firefox", places: [
                place("Caches", "org.mozilla.firefox", "Caches", 318_000_000),
                place("Saved Application State", "org.mozilla.firefox.savedState", "Saved state", 96_000),
                place("Preferences", "org.mozilla.firefox.plist", "Preferences", 12_000),
            ], lastChanged: ago(months: 9)),
            Leftover(id: "com.getdropbox.dropbox", name: "Dropbox", places: [
                place("Application Support", "com.getdropbox.dropbox", "App data", 204_000_000),
                place("Preferences", "com.getdropbox.dropbox.plist", "Preferences", 8_000),
            ], lastChanged: ago(months: 13)),
            Leftover(id: "com.skype.skype", name: "Skype", places: [
                place("Caches", "com.skype.skype", "Caches", 88_000_000),
                place("Preferences", "com.skype.skype.plist", "Preferences", 16_000),
            ], lastChanged: ago(months: 26)),
            Leftover(id: "com.evernote.Evernote", name: "Evernote", places: [
                place("Containers", "com.evernote.Evernote", "App data", 61_000_000),
            ], lastChanged: ago(months: 18)),
        ]

        var report = ApplicationsReport.build(apps: apps, leftovers: leftovers, scanned: scanned)
        // The stand-in icons take their four fills in turn, in the order of the list.
        for i in report.apps.indices { report.apps[i].tone = i % 4 }
        return report
    }

    /// The day the mockups were drawn for: 26 December 2026, 09:41.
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
