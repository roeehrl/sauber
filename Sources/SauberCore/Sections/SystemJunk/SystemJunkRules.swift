import Foundation

/// The rules of the System Junk section, written down as data: where each kind of junk
/// lives, how it is removed and the words that explain it. Everything in here rebuilds
/// itself, so every rule is selected for the user.
///
/// Rules that depend on what is installed (one per Sparkle folder, one per staged update)
/// are made by the functions at the end; the scanner fills in the folders it finds.
public enum SystemJunkRules {
    /// Rows smaller than this are folded into one "N smaller logs" row.
    public static let foldBelowBytes: Int64 = 10 * .megabyte

    /// Updater files changed more recently than this are left alone: an update may be
    /// downloading or installing right now.
    public static let updaterQuietSeconds: TimeInterval = 600

    // MARK: - Logs

    public static let logs = Rule(
        id: "junk.logs", section: .systemJunk, group: SystemJunkKindID.logs.rawValue,
        title: "Logs", targets: [.children("~/Library/Logs")], method: .deleteContents,
        why: "Logs record what an app did. The app starts new ones the next time it runs, so the only thing you lose is history you were not reading.",
        whatHappens: "Deleted right away. Logs never go to the Trash.",
        foldBelowBytes: foldBelowBytes)

    // MARK: - App caches

    public static let appCaches = Rule(
        id: "junk.caches", section: .systemJunk, group: SystemJunkKindID.appCaches.rawValue,
        title: "App caches", targets: [.children("~/Library/Caches")], method: .deleteContents,
        why: "A cache holds copies an app made to work faster: downloaded pictures, compiled pages, lookups. The app fills it again as you use it.",
        whatHappens: "Deleted right away. The app may take a moment longer the first time it opens.",
        foldBelowBytes: foldBelowBytes)

    /// Caches below `~/Library/Caches` that the Developer section lists with its own rules
    /// (package managers, build tools, Xcode, editors). Left out here so nothing is counted
    /// twice.
    public static let developerOwnedCaches: Set<String> = [
        "go-build", "goimports", "golangci-lint", "gopls", "CocoaPods", "ms-playwright", "ms-playwright-go",
        "pnpm", "pip", "pipenv", "pypoetry", "uv", "bun", "deno", "Yarn", "yarn", "node-gyp", "typescript",
        "electron", "electron-builder", "org.swift.swiftpm", "org.carthage.CarthageKit", "com.apple.dt.Xcode",
        "com.apple.dt.xcodebuild", "com.apple.dt.Instruments", "JetBrains", "cargo-xwin", "sccache", "ccache",
        "bazel", "gradle", "flutter", "dart", "puppeteer", "Cypress", "pre-commit", "terraform", "turbo",
        "cursor-compile-cache", "org.webkit.Playwright", "com.google.android.studio",
    ]

    /// The same, for names that carry a version: "Google/AndroidStudio2025.1".
    public static let developerOwnedPrefixes: [String] = ["AndroidStudio", "com.jetbrains.", "com.microsoft.VSCode"]

    /// Folders below `~/Library/Caches` that belong to macOS itself and are named without
    /// the `com.apple.` prefix. System services keep working files in them (iCloud sync
    /// state, map tiles in use, Wallet passes, files an open app is still writing), so
    /// Sauber never empties them.
    public static let systemOwnedCaches: Set<String> = [
        "CloudKit", "FamilyCircle", "familycircled", "GameKit", "GeoServices", "PassKit", "TemporaryItems",
        "Metadata", "askpermissiond", "ckkeyrolld", "storeassetd", "storedownloadd", "SiriTTS",
    ]

    /// Every `com.apple.*` cache is left alone, because most belong to system services that
    /// are running and cannot be seen as open apps. These few are plain caches of apps the
    /// user opens and closes, and are emptied when the app is closed.
    public static let appleCachesSafeToEmpty: Set<String> = [
        "com.apple.helpd", "com.apple.python", "com.apple.Music", "com.apple.TV", "com.apple.podcasts",
        "com.apple.Maps", "com.apple.iBooksX", "com.apple.news",
    ]

    /// Whether a child of `~/Library/Caches` is one Sauber leaves to macOS or to the
    /// Developer section. `inVendorFolder` is true for a child of a shared folder such as
    /// "Google", where only the prefix list applies.
    public static func isLeftOutOfAppCaches(_ name: String, inVendorFolder: Bool = false) -> Bool {
        if name.hasPrefix(".") { return true }
        if developerOwnedPrefixes.contains(where: { name.hasPrefix($0) }) { return true }
        if inVendorFolder { return false }
        if developerOwnedCaches.contains(name) || systemOwnedCaches.contains(name) { return true }
        if name.lowercased().hasPrefix("com.apple.") {
            return !appleCachesSafeToEmpty.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
        if name.caseInsensitiveCompare(AppInfo.bundleID) == .orderedSame || name == AppInfo.name { return true }
        return false
    }

    // MARK: - Browser caches

    private static let browserWhy =
        "Copies of pages, pictures and scripts the browser kept to load sites faster. History, cookies, passwords and open tabs are stored elsewhere and are not touched."
    private static let browserWhat =
        "Deleted right away. Sites load from the network once, then are cached again."

    private static func browser(_ key: String, _ title: String, bundleID: String, _ folders: [String]) -> Rule {
        Rule(
            id: "junk.browser.\(key)", section: .systemJunk, group: SystemJunkKindID.browserCaches.rawValue,
            title: title, targets: folders.map { .path($0) }, method: .deleteContents,
            why: browserWhy, whatHappens: browserWhat, requiresClosedApps: [bundleID])
    }

    /// One rule per browser. Only folders that hold nothing but cache; profiles, history and
    /// cookies live under Application Support and are not listed. Safari's Safe Browsing
    /// data is left alone as well: it is protection, not cache.
    public static let browsers: [Rule] = [
        browser("safari", "Safari", bundleID: "com.apple.Safari", [
            "~/Library/Caches/com.apple.Safari",
            "~/Library/Containers/com.apple.Safari/Data/Library/Caches",
        ]),
        browser("chrome", "Google Chrome", bundleID: "com.google.Chrome", [
            "~/Library/Caches/Google/Chrome",
            "~/Library/Caches/com.google.Chrome",
        ]),
        browser("firefox", "Firefox", bundleID: "org.mozilla.firefox", [
            "~/Library/Caches/Firefox",
            "~/Library/Caches/org.mozilla.firefox",
        ]),
        browser("edge", "Microsoft Edge", bundleID: "com.microsoft.edgemac", [
            "~/Library/Caches/Microsoft Edge",
            "~/Library/Caches/com.microsoft.edgemac",
        ]),
        browser("arc", "Arc", bundleID: "company.thebrowser.Browser", [
            "~/Library/Caches/Arc",
            "~/Library/Caches/company.thebrowser.Browser",
        ]),
        browser("brave", "Brave", bundleID: "com.brave.Browser", [
            "~/Library/Caches/BraveSoftware/Brave-Browser",
            "~/Library/Caches/com.brave.Browser",
        ]),
    ]

    // MARK: - Updater leftovers

    private static let updaterWhy =
        "Files an updater downloaded to install a new version. Once the update is in, nothing uses them; if one is still needed, the updater downloads it again."
    private static let updaterWhat =
        "Deleted right away. Your apps stay on the version they are on."

    public static let homebrewDownloads = Rule(
        id: "junk.updater.homebrew", section: .systemJunk, group: SystemJunkKindID.updaterLeftovers.rawValue,
        title: "Homebrew downloads", targets: [.path("~/Library/Caches/Homebrew/downloads")], method: .deleteContents,
        why: "Archives Homebrew downloaded to install or upgrade packages. Installed packages do not need them; Homebrew downloads an archive again when it does.",
        whatHappens: "Deleted right away. Installed packages are not touched.")

    /// Updaters that always use the same folder.
    public static let fixedUpdaters: [Rule] = [
        homebrewDownloads,
        Rule(
            id: "junk.updater.firefox", section: .systemJunk, group: SystemJunkKindID.updaterLeftovers.rawValue,
            title: "Firefox updates", targets: [.path("~/Library/Caches/Mozilla/updates")], method: .deleteContents,
            why: updaterWhy, whatHappens: updaterWhat, requiresClosedApps: ["org.mozilla.firefox"]),
        Rule(
            id: "junk.updater.microsoft", section: .systemJunk, group: SystemJunkKindID.updaterLeftovers.rawValue,
            title: "Microsoft AutoUpdate downloads", targets: [.path("~/Library/Caches/com.microsoft.autoupdate2")],
            method: .deleteContents, why: updaterWhy, whatHappens: updaterWhat,
            requiresClosedApps: ["com.microsoft.autoupdate2"]),
        Rule(
            id: "junk.updater.zoom", section: .systemJunk, group: SystemJunkKindID.updaterLeftovers.rawValue,
            title: "Zoom installer", targets: [.path("~/Library/Application Support/zoom.us/AutoUpdater")],
            method: .deleteContents, why: updaterWhy, whatHappens: updaterWhat, requiresClosedApps: ["us.zoom.xos"]),
    ]

    /// The name of the folder Sparkle keeps its downloads in, inside an app's cache folder.
    public static let sparkleFolderName = "org.sparkle-project.Sparkle"
    /// The ending of the folder Squirrel (ShipIt) stages an update in: "<bundle ID>.ShipIt".
    public static let squirrelSuffix = ".ShipIt"
    /// The ending of the folder electron-updater downloads into: "<name>-updater".
    public static let electronUpdaterSuffix = "-updater"

    private static func found(_ key: String, folder: String, owners: [String]) -> Rule {
        Rule(
            id: "junk.updater.\(key):\(folder)", section: .systemJunk,
            group: SystemJunkKindID.updaterLeftovers.rawValue, title: "Update files",
            targets: [.path(folder)], method: .delete, why: updaterWhy, whatHappens: updaterWhat,
            requiresClosedApps: owners)
    }

    /// Sparkle's downloads for one app: "~/Library/Caches/<bundle ID>/org.sparkle-project.Sparkle".
    /// `owners` are the apps that must be closed first, by bundle ID.
    public static func sparkle(folder: String, owners: [String]) -> Rule {
        found("sparkle", folder: folder, owners: owners)
    }

    /// An update Squirrel staged for one app: "~/Library/Caches/<bundle ID>.ShipIt".
    public static func squirrel(folder: String, owners: [String]) -> Rule {
        found("squirrel", folder: folder, owners: owners)
    }

    /// What electron-updater downloaded for one app: "~/Library/Caches/<name>-updater".
    public static func electronUpdater(folder: String, owners: [String]) -> Rule {
        found("electron", folder: folder, owners: owners)
    }

    // MARK: - Thumbnail caches

    /// Where the Quick Look thumbnail cache is, below the per-user cache folder
    /// (`getconf DARWIN_USER_CACHE_DIR`). The first is where macOS keeps it now, the second
    /// where older versions did.
    public static let thumbnailCacheFolders = [
        "com.apple.quicklook.ThumbnailsAgent/com.apple.QuickLook.thumbnailcache",
        "com.apple.QuickLook.thumbnailcache",
    ]

    /// The Quick Look thumbnail cache at `path`. It is cleared with the system's own reset
    /// rather than by removing files, since the thumbnail service has the cache open.
    public static func thumbnails(path: String) -> Rule {
        Rule(
            id: "junk.thumbnails.quicklook", section: .systemJunk,
            group: SystemJunkKindID.thumbnailCaches.rawValue, title: "Quick Look thumbnails",
            targets: [.path(path)], method: .command(tool: "qlmanage", arguments: ["-r", "cache"]),
            why: "Small previews Finder and Quick Look drew for your files. macOS draws them again when a folder is opened.",
            whatHappens: "Sauber runs the system's own reset, qlmanage -r cache. Icons in big folders appear a moment later the first time.")
    }

    // MARK: - System folders (root helper)

    public static let systemWhy =
        "Caches and logs that system services wrote outside your home folder. macOS and the services write new ones as they run."
    public static let systemWhat =
        "Cleared by Sauber's helper tool, which keeps its own short list of folders. Deleted right away."
    public static let systemEvidence = "/Library/Logs, /private/var/log and /Library/Caches"

    // MARK: - Words

    /// What the rows say happens when Settings sends caches to the Trash instead.
    public static let trashWhatHappens =
        "Moved to the Trash, as chosen in Settings. The space is free once you empty the Trash."

    /// Every rule that does not depend on what is installed.
    public static var fixed: [Rule] { [logs, appCaches] + browsers + fixedUpdaters }

    /// What this section sees and leaves alone. The Trash is listed with its size by the
    /// screen; it is never selected and never emptied here.
    public static let leftAlone: [SystemJunkNote] = [
        SystemJunkNote(id: "languages", title: "Language files", detail: "Small gain, and updates put them back."),
        SystemJunkNote(id: "versions", title: "Document versions", detail: "Deleting them erases file history."),
        SystemJunkNote(id: trashNoteID, title: "Trash", detail: "Holds your files. Yours to empty."),
    ]

    public static let trashNoteID = "trash"
}

/// Sizes as this section's kind list shows them: in gigabytes with one decimal, so the
/// column adds up to the figure at the top ("0.5 GB"), and in Finder's units below a
/// tenth of a gigabyte.
public enum SystemJunkFormat {
    public static func size(_ bytes: Int64, units: ByteUnits = .decimal) -> String {
        let gb = ByteFormat.gigabytes(bytes, units: units)
        return gb == "0.0" ? ByteFormat.string(bytes, units: units) : gb + " GB"
    }
}
