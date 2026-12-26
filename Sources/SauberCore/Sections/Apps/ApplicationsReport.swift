import Foundation

/// Where an app came from, as far as Sauber can tell.
public enum AppSource: String, Codable, Sendable {
    /// It carries a Mac App Store receipt.
    case appStore
    /// A Homebrew cask put it there.
    case homebrew
    /// Downloaded and installed by hand, or by the app's own installer.
    case direct

    /// The words shown after the vendor in the inspector, or nil when there is nothing to add.
    public var label: String? {
        switch self {
        case .appStore: "Mac App Store"
        case .homebrew: "Homebrew"
        case .direct: nil
        }
    }
}

/// One piece of an app on the disk: the app itself, its caches, its preferences. The
/// inspector lists them under "What goes".
public struct AppPart: Sendable, Codable, Identifiable, Hashable {
    public enum Kind: String, Codable, Sendable {
        /// The .app itself.
        case bundle
        /// The sandbox container in ~/Library/Containers.
        case container
        /// ~/Library/Application Support.
        case support
        case caches
        case preferences
        case savedState
        /// HTTPStorages and WebKit: cookies and site data of the app's own web views.
        case webData
        case logs
        /// ~/Library/Application Scripts.
        case scripts
        /// Launch agents in ~/Library/LaunchAgents whose label starts with the bundle ID.
        case launchAgents
        /// A browser profile or similar in a vendor's folder: bookmarks, history, sign-ins.
        case profile
        /// A folder of the user's own documents that the app made, such as a library in ~/Movies.
        case yourFiles
        /// Files in /Library. Only the helper tool can remove them.
        case system
    }

    public var id: String
    public var kind: Kind
    /// "iMovie.app", "App data", "Caches".
    public var title: String
    /// The folder the part is in, as the row shows it.
    public var evidence: String
    public var paths: [URL]
    public var bytes: Int64
    /// Whether it is ticked when the inspector opens.
    public var selected: Bool
    /// Why Sauber will not remove it, if it will not.
    public var blocked: String?
    /// When a file in it last changed. An app that writes to its own data has been running.
    public var changed: Date?
    /// The scan found the user's own things inside: documents an app keeps in its container,
    /// a database, saved games.
    public var hasDocuments: Bool

    public init(
        id: String, kind: Kind, title: String, evidence: String, paths: [URL], bytes: Int64,
        selected: Bool, blocked: String? = nil, changed: Date? = nil, hasDocuments: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.evidence = evidence
        self.paths = paths
        self.bytes = bytes
        self.selected = selected
        self.blocked = blocked
        self.changed = changed
        self.hasDocuments = hasDocuments
    }

    /// The user's own documents: never ticked for them.
    public var isYourFiles: Bool { kind == .yourFiles }
    /// It holds something that cannot be recreated, so it starts unticked and carries a pill.
    public var holdsData: Bool { kind == .yourFiles || kind == .profile || hasDocuments }
    /// Removed by the helper tool, not moved to the Trash.
    public var needsHelper: Bool { kind == .system }
    /// What a reset removes: everything the app wrote for itself. Never the app, never the
    /// user's documents, and never what was installed with the app: without its launch agents
    /// and its files in /Library the app that stays would not work.
    public var isAppData: Bool {
        switch kind {
        case .bundle, .yourFiles, .launchAgents, .system: false
        default: true
        }
    }
}

/// What Sauber knows about a newer version of an app.
public enum AppUpdateState: Sendable, Codable, Hashable {
    /// The app has no feed, receipt or cask Sauber can ask.
    case notChecked
    case upToDate
    case available(AppUpdate)
    /// The check failed. This is not "up to date": the reason is shown.
    case unknown(String)

    public var update: AppUpdate? {
        if case .available(let u) = self { return u }
        return nil
    }

    public var isUnknown: Bool {
        if case .unknown = self { return true }
        return false
    }
}

/// A newer version of an installed app, and how the user gets it.
public struct AppUpdate: Sendable, Codable, Identifiable, Hashable {
    /// Who told Sauber about the version.
    public enum Channel: String, Codable, Sendable {
        /// The app's own Sparkle feed.
        case sparkle
        case appStore
        case homebrew

        public var label: String {
            switch self {
            case .sparkle: "Own updater"
            case .appStore: "App Store"
            case .homebrew: "Homebrew"
            }
        }
    }

    /// What "Update" does. Sauber never installs another app's update itself.
    public enum Action: Sendable, Codable, Hashable {
        /// Open the app, so its own updater can run.
        case openApp(URL)
        /// Open the app's page in the App Store.
        case appStore(URL)
        /// Show this Homebrew command for the user to run.
        case brew(String)
    }

    /// The app's ID in the report (its path).
    public var id: String
    public var name: String
    public var bundleID: String
    public var installedVersion: String
    public var availableVersion: String
    public var channel: Channel
    public var action: Action

    public init(
        id: String, name: String, bundleID: String, installedVersion: String, availableVersion: String,
        channel: Channel, action: Action
    ) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.installedVersion = installedVersion
        self.availableVersion = availableVersion
        self.channel = channel
        self.action = action
    }
}

/// An app in /Applications, /Applications/Utilities or ~/Applications.
public struct InstalledApp: Sendable, Codable, Identifiable, Hashable {
    /// The path of the bundle.
    public var id: String
    public var name: String
    public var bundleID: String
    /// CFBundleShortVersionString: the version people read.
    public var version: String
    /// CFBundleVersion: the build, which update feeds compare.
    public var build: String
    /// Who made it: the name on the signing certificate, "Apple", or "Mac App Store" when
    /// the store signed it and the maker is not known.
    public var vendor: String
    public var teamID: String?
    public var source: AppSource
    public var url: URL
    /// The last sign that it was used: when Spotlight saw it opened, or when it last wrote
    /// to its own data if that is later, or the time of the scan if it was open. Nil: never.
    public var lastOpened: Date?
    /// When it was added to this Mac.
    public var installed: Date?
    public var isRunning: Bool
    /// Not opened for six months, and something Sauber may offer to remove.
    public var isUnused: Bool
    /// Why Sauber never offers to remove it ("Part of macOS"), or nil.
    public var protection: String?
    /// Another copy with the same bundle ID is installed, so the data is shared.
    public var hasOtherCopy: Bool
    /// The bundle belongs to the administrator, as App Store apps do: Finder can move it to
    /// the Trash after asking for a password, and Sauber cannot.
    public var needsAdministrator: Bool
    /// The bundle first, then its data, then the user's own files.
    public var parts: [AppPart]
    public var update: AppUpdateState
    /// The letters of the stand-in icon. The real icon is used outside the demo.
    public var letters: String
    /// Which of the four stand-in fills the icon gets.
    public var tone: Int

    public init(
        id: String, name: String, bundleID: String, version: String, build: String = "", vendor: String,
        teamID: String? = nil, source: AppSource = .direct, url: URL, lastOpened: Date? = nil,
        installed: Date? = nil, isRunning: Bool = false, isUnused: Bool = false, protection: String? = nil,
        hasOtherCopy: Bool = false, parts: [AppPart] = [], update: AppUpdateState = .notChecked,
        letters: String? = nil, tone: Int = 0, needsAdministrator: Bool = false
    ) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.version = version
        self.build = build
        self.vendor = vendor
        self.teamID = teamID
        self.source = source
        self.url = url
        self.lastOpened = lastOpened
        self.installed = installed
        self.isRunning = isRunning
        self.isUnused = isUnused
        self.protection = protection
        self.hasOtherCopy = hasOtherCopy
        self.needsAdministrator = needsAdministrator
        self.parts = parts
        self.update = update
        self.letters = letters ?? Self.letters(for: name)
        self.tone = tone
    }

    public var bundleBytes: Int64 { parts.filter { $0.kind == .bundle }.reduce(0) { $0 + $1.bytes } }
    public var dataBytes: Int64 { parts.filter { $0.kind != .bundle }.reduce(0) { $0 + $1.bytes } }
    /// The app with everything that belongs to it: the figure in the "With data" column.
    public var totalBytes: Int64 { parts.reduce(0) { $0 + $1.bytes } }
    /// What an uninstall removes when the user changes nothing.
    public var defaultRemovalBytes: Int64 {
        parts.filter { $0.selected && $0.blocked == nil }.reduce(0) { $0 + $1.bytes }
    }
    /// May be ticked for uninstalling right now.
    public var isRemovable: Bool { protection == nil && !isRunning }

    /// Two letters for the stand-in icon: "Xcode" → "Xc", "iTerm" → "iT", "Google Chrome" → "GC".
    public static func letters(for name: String) -> String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.count >= 2, let a = words[0].first, let b = words[1].first {
            return String(a).uppercased() + String(b).uppercased()
        }
        return String((words.first.map(String.init) ?? name).prefix(2))
    }
}

/// Support files in ~/Library that belong to no installed app.
public struct Leftover: Sendable, Codable, Identifiable, Hashable {
    public struct Place: Sendable, Codable, Identifiable, Hashable {
        public var url: URL
        /// "App data", "Caches", "Preferences".
        public var title: String
        /// The path as the row shows it.
        public var evidence: String
        public var bytes: Int64

        public var id: String { url.path }

        public init(url: URL, title: String, evidence: String, bytes: Int64) {
            self.url = url
            self.title = title
            self.evidence = evidence
            self.bytes = bytes
        }
    }

    /// The bundle ID the files are named after.
    public var id: String
    /// A readable guess at the app's name, from the last part of the ID.
    public var name: String
    public var places: [Place]
    /// When anything in it last changed.
    public var lastChanged: Date?

    public init(id: String, name: String, places: [Place], lastChanged: Date? = nil) {
        self.id = id
        self.name = name
        self.places = places
        self.lastChanged = lastChanged
    }

    public var bytes: Int64 { places.reduce(0) { $0 + $1.bytes } }
}

/// What a scan of this section found.
public struct ApplicationsReport: SectionReport {
    public static let section = SectionID.applications
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?
    /// Largest first.
    public var apps: [InstalledApp]
    /// Largest first. Never selected for the user.
    public var leftovers: [Leftover]
    /// The newer versions that were found, in the order of `apps`. Each app also carries
    /// its own; this is the list for the Overview and the command line.
    public var updates: [AppUpdate]
    /// When the scan ran. "14 months ago" is counted from here.
    public var scanned: Date
    /// The helper tool was installed at scan time, so files in /Library are offered.
    public var helperInstalled: Bool
    /// What the scan could not look at, in plain words.
    public var notes: [String]

    public init(
        totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil,
        apps: [InstalledApp] = [], leftovers: [Leftover] = [], scanned: Date = Date(),
        helperInstalled: Bool = false, notes: [String] = []
    ) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
        self.apps = apps
        self.leftovers = leftovers
        self.updates = apps.compactMap(\.update.update)
        self.scanned = scanned
        self.helperInstalled = helperInstalled
        self.notes = notes
    }

    /// A report whose totals, headline and attention are worked out from the apps.
    public static func build(
        apps: [InstalledApp], leftovers: [Leftover], scanned: Date, helperInstalled: Bool = false,
        notes: [String] = []
    ) -> ApplicationsReport {
        var report = ApplicationsReport(
            apps: apps.sorted(by: Self.largestFirst),
            leftovers: leftovers.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) },
            scanned: scanned, helperInstalled: helperInstalled, notes: notes)
        report.refresh()
        return report
    }

    /// Largest first; equal sizes by name, so the order never jumps.
    public static func largestFirst(_ a: InstalledApp, _ b: InstalledApp) -> Bool {
        if a.totalBytes != b.totalBytes { return a.totalBytes > b.totalBytes }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    // MARK: - What the lists are made of

    public var unusedApps: [InstalledApp] { apps.filter(\.isUnused) }
    /// Apps whose update check failed.
    public var uncheckedApps: [InstalledApp] { apps.filter(\.update.isUnknown) }
    public var leftoverBytes: Int64 { leftovers.reduce(0) { $0 + $1.bytes } }

    public func app(_ id: String) -> InstalledApp? {
        apps.first { $0.id == id }
    }

    /// Works the totals and the two lines of text out again, after the lists changed.
    public mutating func refresh() {
        updates = apps.compactMap(\.update.update)
        let unused = unusedApps
        let updateCount = updates.count
        // Two copies of an app list the same data. It is on the disk once.
        var counted = Set<[URL]>()
        let found = apps.flatMap(\.parts).reduce(Int64(0)) { counted.insert($1.paths).inserted ? $0 + $1.bytes : $0 }
        totals = SectionTotals(
            foundBytes: found,
            safeBytes: 0,
            reviewBytes: unused.reduce(0) { $0 + $1.defaultRemovalBytes },
            items: apps.count)

        var bits: [String] = []
        if updateCount > 0 { bits.append("\(ByteFormat.count(updateCount)) \(updateCount == 1 ? "update" : "updates")") }
        if !unused.isEmpty { bits.append("\(ByteFormat.count(unused.count)) not opened in 6 months") }
        if bits.isEmpty {
            headline = apps.isEmpty ? "No apps found" : "\(ByteFormat.count(apps.count)) \(apps.count == 1 ? "app" : "apps"), all in use"
        } else {
            headline = bits.joined(separator: " · ")
        }
        attention = updateCount > 0
            ? Attention("\(ByteFormat.count(updateCount)) \(updateCount == 1 ? "update" : "updates")", tone: .neutral)
            : nil
    }

    // MARK: - After an action

    /// The report without these apps, for after an uninstall.
    public func removingApps(_ ids: Set<String>) -> ApplicationsReport {
        var copy = self
        copy.apps.removeAll { ids.contains($0.id) }
        copy.refresh()
        return copy
    }

    /// The report with these parts of an app gone, for after a reset.
    public func removingParts(_ partIDs: Set<String>, of appID: String) -> ApplicationsReport {
        var copy = self
        guard let i = copy.apps.firstIndex(where: { $0.id == appID }) else { return self }
        copy.apps[i].parts.removeAll { partIDs.contains($0.id) }
        copy.apps.sort(by: Self.largestFirst)
        copy.refresh()
        return copy
    }

    public func removingLeftovers(_ ids: Set<String>) -> ApplicationsReport {
        var copy = self
        copy.leftovers.removeAll { ids.contains($0.id) }
        return copy
    }
}
