import Foundation

/// The apps installed on this Mac, as far as this section needs them: to call a cache
/// folder by the name of its app, and to know which app must be closed before a folder is
/// emptied. Built by reading each app's `Info.plist`; nothing is launched.
public struct SystemJunkApps: Sendable {
    /// Lowercased bundle ID → the bundle ID as the app writes it.
    public private(set) var bundleIDs: [String: String] = [:]
    /// Lowercased bundle ID → the app's name as Finder shows it.
    public private(set) var names: [String: String] = [:]
    /// Lowercased app name → bundle ID.
    public private(set) var byName: [String: String] = [:]
    /// electron-updater's download folder name → the bundle ID of the app it belongs to.
    public private(set) var updaterFolders: [String: String] = [:]

    public init() {}

    /// The folders apps are installed in.
    public static let appFolders = [
        "/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
        "~/Applications",
    ]

    /// Reads the installed apps.
    public static func installed(_ env: SystemEnvironment) -> SystemJunkApps {
        var apps = SystemJunkApps()
        guard !env.isDemo else { return apps }
        var suites: [URL] = []
        for folder in appFolders {
            for child in FSScan.children(env.expand(folder)) {
                if child.pathExtension == "app" {
                    apps.add(child)
                } else if FSScan.isFolder(child) {
                    suites.append(child)
                }
            }
        }
        // Apps that come in a folder of their own: "/Applications/Setapp/…".
        for suite in suites {
            for child in FSScan.children(suite) where child.pathExtension == "app" { apps.add(child) }
        }
        return apps
    }

    /// Adds one app bundle.
    public mutating func add(_ app: URL) {
        let contents = app.appendingPathComponent("Contents")
        guard let info = NSDictionary(contentsOf: contents.appendingPathComponent("Info.plist")) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty
        else { return }
        let name = app.deletingPathExtension().lastPathComponent
        let key = bundleID.lowercased()
        // The first copy found wins, so /Applications is preferred over ~/Applications.
        guard bundleIDs[key] == nil else { return }
        bundleIDs[key] = bundleID
        names[key] = name
        if byName[name.lowercased()] == nil { byName[name.lowercased()] = bundleID }
        if let folder = Self.updaterCacheFolder(contents.appendingPathComponent("Resources/app-update.yml")) {
            updaterFolders[folder] = bundleID
        }
    }

    /// The `updaterCacheDirName` an Electron app ships in its `app-update.yml`.
    static func updaterCacheFolder(_ file: URL) -> String? {
        guard let data = try? Data(contentsOf: file), data.count < 64_000 else { return nil }
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "updaterCacheDirName" else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            return value.isEmpty ? nil : value
        }
        return nil
    }

    /// The name of an app, or something readable made from its bundle ID.
    public func name(_ bundleID: String) -> String {
        if let n = names[bundleID.lowercased()] { return n }
        return Self.wellKnown[bundleID] ?? bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }

    /// The name of an installed app, or nil if no app with this bundle ID is installed.
    public func installedName(_ bundleID: String) -> String? {
        names[bundleID.lowercased()]
    }

    /// Whether one of these is an installed app. A bundle ID that is only a guess from a
    /// folder's name ("org.swift.swiftpm") may be a tool, which never shows as open.
    func hasInstalled(_ ids: [String]) -> Bool {
        ids.contains { installedName($0) != nil }
    }

    /// Apps this section names in its rules, for when they are not in the usual folders.
    static let wellKnown: [String: String] = [
        "com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome", "org.mozilla.firefox": "Firefox",
        "org.mozilla.firefoxdeveloperedition": "Firefox Developer Edition", "org.mozilla.nightly": "Firefox Nightly",
        "com.microsoft.edgemac": "Microsoft Edge", "company.thebrowser.Browser": "Arc", "com.brave.Browser": "Brave",
        "us.zoom.xos": "Zoom", "com.microsoft.autoupdate2": "Microsoft AutoUpdate",
    ]

    /// Folders several apps of one maker share, where the maker's bundle IDs do not contain the
    /// folder's name. Lowercased folder name → how those bundle IDs start.
    static let vendorFolders: [String: String] = ["bravesoftware": "com.brave."]

    /// Whether a name is written like a bundle ID: "com.spotify.client".
    public static func looksLikeBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, !name.contains(" ") else { return false }
        return parts.allSatisfy { !$0.isEmpty }
    }

    /// Letters and digits only, lowercased: "@opencodedesktop" → "opencodedesktop".
    static func squashed(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// The apps a folder in `~/Library/Caches` or `~/Library/Logs` belongs to, by bundle ID:
    /// the ones that must be closed before it is emptied. Empty when the folder cannot be
    /// tied to an app.
    ///
    /// A folder belongs to an app when it is named after the app's bundle ID, after one of
    /// its helpers ("<bundle ID>.helper"), or after the app itself ("Blender"). For an app
    /// that is running the match is looser, to be on the safe side: its bundle ID only has
    /// to contain the folder's name ("Train at Home" and "com.electron.train-at-home"), or to
    /// end in it when the name is short ("Zed" and "dev.zed.Zed").
    public func owners(ofCacheFolder name: String, running: Set<String>) -> [String] {
        let lower = name.lowercased()
        let squashedName = Self.squashed(name)
        var out: [String] = []
        func add(_ id: String) {
            if !out.contains(id) { out.append(id) }
        }
        // An app that is running now, wherever it is installed.
        for id in running.sorted() {
            let r = id.lowercased()
            if lower == r || lower.hasPrefix(r + ".") {
                add(id)
            } else if squashedName.count >= 5, Self.squashed(id).contains(squashedName) {
                add(id)
            } else if !squashedName.isEmpty, r.split(separator: ".").last.map({ Self.squashed(String($0)) }) == squashedName {
                add(id)
            } else if let maker = Self.vendorFolders[lower], r.hasPrefix(maker) {
                add(id)
            }
        }
        if let id = bundleIDs[lower] { add(id) }
        // A helper's cache: the longest installed bundle ID the name starts with.
        if let id = bundleIDs.keys.filter({ lower.hasPrefix($0 + ".") }).max(by: { $0.count < $1.count }),
           let written = bundleIDs[id] {
            add(written)
        }
        if let id = byName[lower] { add(id) }
        if out.isEmpty, Self.looksLikeBundleID(name) { add(name) }
        return out
    }

    /// The apps an electron-updater folder ("<name>-updater") belongs to. The app says which
    /// folder it uses in its `app-update.yml`. When no installed app claims the folder, an
    /// installed app whose bundle ID ends in the name, or whose own name is the name, is
    /// taken to be the owner, and so is any running app whose bundle ID contains it.
    public func owners(ofUpdaterFolder name: String, running: Set<String>) -> [String] {
        if let id = updaterFolders[name] { return [id] }
        let stem = Self.squashed(String(name.dropLast(SystemJunkRules.electronUpdaterSuffix.count)))
        guard stem.count >= 4 else { return [] }
        var out = running.sorted().filter { Self.squashed($0).contains(stem) }
        for (key, id) in bundleIDs.sorted(by: { $0.key < $1.key }) where !out.contains(id) {
            if Self.squashed(key).hasSuffix(stem) || Self.squashed(names[key] ?? "") == stem { out.append(id) }
        }
        return out
    }
}
