import Foundation

// MARK: - Comparing versions

/// Compares version strings the way Sparkle does, so Sauber agrees with an app's own
/// updater about what "newer" means: "1.10" is newer than "1.9", "2.0" is newer than "2.0b3".
public enum VersionCompare {
    private enum Kind { case number, text, separator }

    private static func kind(_ c: Character) -> Kind {
        if c.isASCII, c.isNumber { return .number }
        if c.isLetter || c.isNumber { return .text }
        return .separator
    }

    /// "1.2b3" → ["1", ".", "2", "b", "3"].
    private static func split(_ version: String) -> [(Kind, String)] {
        var out: [(Kind, String)] = []
        for c in version.trimmingCharacters(in: .whitespacesAndNewlines) {
            let k = kind(c)
            if let last = out.last, last.0 == k, k != .separator {
                out[out.count - 1].1.append(c)
            } else {
                out.append((k, String(c)))
            }
        }
        return out
    }

    /// Numbers of any length, without overflow: leading zeros off, then length, then digits.
    private static func compareNumbers(_ a: String, _ b: String) -> ComparisonResult {
        let x = String(a.drop { $0 == "0" }), y = String(b.drop { $0 == "0" })
        if x.count != y.count { return x.count < y.count ? .orderedAscending : .orderedDescending }
        return x == y ? .orderedSame : (x < y ? .orderedAscending : .orderedDescending)
    }

    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = split(a), y = split(b)
        for i in 0..<min(x.count, y.count) {
            let (ka, va) = x[i], (kb, vb) = y[i]
            switch (ka, kb) {
            case (.number, .number):
                let r = compareNumbers(va, vb)
                if r != .orderedSame { return r }
            case (.text, .text):
                let r = va.compare(vb, options: .caseInsensitive)
                if r != .orderedSame { return r }
            case (.separator, .separator):
                continue
            // "1.5" against "1.b": a number or a dot beats letters, a number beats a dot.
            case (.text, _): return .orderedAscending
            case (_, .text): return .orderedDescending
            case (.number, .separator): return .orderedDescending
            case (.separator, .number): return .orderedAscending
            }
        }
        if x.count == y.count { return .orderedSame }
        // The longer one has something extra. Letters mean a pre-release ("2.0b1" is older
        // than "2.0"); anything else means a later version ("2.0.1" is newer than "2.0").
        let longerIsA = x.count > y.count
        let extra = (longerIsA ? x : y)[min(x.count, y.count)]
        // A trailing ".0" changes nothing: "2.0" and "2.0.0" are the same version.
        let rest = (longerIsA ? x : y)[min(x.count, y.count)...]
        if rest.allSatisfy({ $0.0 == .separator || ($0.0 == .number && $0.1.allSatisfy { $0 == "0" }) }) {
            return .orderedSame
        }
        let longerIsNewer = extra.0 != .text
        return longerIsA == longerIsNewer ? .orderedDescending : .orderedAscending
    }

    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        compare(candidate, installed) == .orderedDescending
    }
}

// MARK: - Sparkle feeds

/// One release in an app's Sparkle feed.
public struct AppcastItem: Sendable, Equatable {
    /// The build, which Sparkle compares with CFBundleVersion.
    public var version: String
    /// The version people read.
    public var shortVersion: String?
    public var minimumSystem: String?
    public var maximumSystem: String?
    /// "beta" and the like. Releases on a channel are not offered to everyone.
    public var channel: String?
    public var os: String?
}

public enum Appcast {
    /// The releases in a feed, or nil when it is not a feed at all.
    public static func items(_ data: Data) -> [AppcastItem]? {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.sawFeed else { return nil }
        return delegate.items
    }

    /// The newest release this Mac could install: not on a beta channel, for macOS, and not
    /// asking for a newer system than `system`.
    public static func latest(_ items: [AppcastItem], system: String) -> AppcastItem? {
        items
            .filter { $0.channel == nil && ($0.os == nil || $0.os?.lowercased() == "macos") }
            .filter { item in
                if let least = item.minimumSystem, VersionCompare.compare(least, system) == .orderedDescending { return false }
                if let most = item.maximumSystem, VersionCompare.compare(most, system) == .orderedAscending { return false }
                return true
            }
            .max { VersionCompare.compare($0.version, $1.version) == .orderedAscending }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var items: [AppcastItem] = []
        var sawFeed = false
        private var current: [String: String]?
        private var text = ""

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            text = ""
            switch name {
            case "rss", "channel": sawFeed = true
            case "item": current = [:]
            case "enclosure":
                // Older feeds carry the version on the enclosure instead of in its own element.
                for key in ["sparkle:version", "sparkle:shortVersionString", "sparkle:os"] {
                    if let v = attributes[key], current?[key] == nil { current?[key] = v }
                }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            text += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "sparkle:version", "sparkle:shortVersionString", "sparkle:minimumSystemVersion",
                 "sparkle:maximumSystemVersion", "sparkle:channel":
                if !value.isEmpty { current?[name] = value }
            case "item":
                if let c = current, let version = c["sparkle:version"], !version.isEmpty {
                    items.append(AppcastItem(
                        version: version, shortVersion: c["sparkle:shortVersionString"],
                        minimumSystem: c["sparkle:minimumSystemVersion"], maximumSystem: c["sparkle:maximumSystemVersion"],
                        channel: c["sparkle:channel"], os: c["sparkle:os"]))
                }
                current = nil
            default: break
            }
            text = ""
        }
    }
}

// MARK: - The App Store

/// What the App Store says about one app.
public struct StoreListing: Sendable, Equatable {
    public var bundleID: String
    public var version: String
    public var trackID: Int?
    /// Who sells it: the vendor's name for an app the store signed.
    public var seller: String?
    /// The store answered with the Mac app. Some apps (WhatsApp) are sold as one app for every
    /// device, and for those it describes only the iPhone one.
    public var isMac: Bool

    /// The app's page, opened in the App Store app.
    public var pageURL: URL? {
        trackID.flatMap { URL(string: "macappstore://apps.apple.com/app/id\($0)") }
    }
}

public enum StoreLookup {
    /// The address that asks the store about these bundle IDs.
    public static func url(bundleIDs: [String], country: String) -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/lookup")
        c?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleIDs.joined(separator: ",")),
            URLQueryItem(name: "media", value: "software"),
            URLQueryItem(name: "entity", value: "desktopSoftware"),
            URLQueryItem(name: "country", value: country),
        ]
        return c?.url
    }

    /// The apps in the store's answer, Mac apps first, or nil when it is not an answer.
    public static func listings(_ data: Data) -> [StoreListing]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]]
        else { return nil }
        let all = results.compactMap { r -> StoreListing? in
            guard let kind = r["kind"] as? String, kind == "mac-software" || kind == "software",
                  let id = r["bundleId"] as? String, let version = r["version"] as? String, !version.isEmpty
            else { return nil }
            return StoreListing(
                bundleID: id, version: version, trackID: (r["trackId"] as? NSNumber)?.intValue,
                seller: (r["artistName"] as? String) ?? (r["sellerName"] as? String),
                isMac: kind == "mac-software")
        }
        return all.filter(\.isMac) + all.filter { !$0.isMac }
    }
}

// MARK: - Homebrew casks

/// An app Homebrew installed.
public struct BrewCask: Sendable, Equatable {
    /// The cask's name: "google-chrome".
    public var token: String
    /// The file names of the apps it installed: "Google Chrome.app".
    public var apps: [String]
    /// For a cask that runs an installer and so names no app: the bundle and package IDs its
    /// receipt lists.
    public var ids: [String]

    public init(token: String, apps: [String], ids: [String] = []) {
        self.token = token
        self.apps = apps
        self.ids = ids
    }
}

public enum BrewCasks {
    /// The casks in Homebrew's Caskroom, read from the receipts Homebrew writes.
    public static func installed(_ env: SystemEnvironment) -> [BrewCask] {
        var out: [BrewCask] = []
        for root in ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"] {
            for folder in FSScan.children(env.expand(root)) where FSScan.isFolder(folder) {
                let token = folder.lastPathComponent
                guard isToken(token) else { continue }
                let artifacts = receiptArtifacts(folder.appendingPathComponent(".metadata/INSTALL_RECEIPT.json"))
                var apps = receiptApps(artifacts)
                if apps.isEmpty {
                    // Homebrew before receipts: the app, or a link to it, sits in the version folder.
                    apps = FSScan.children(folder)
                        .filter { !$0.lastPathComponent.hasPrefix(".") }
                        .flatMap(FSScan.children)
                        .map(\.lastPathComponent)
                        .filter { $0.lowercased().hasSuffix(".app") }
                }
                let ids = apps.isEmpty ? receiptIDs(artifacts) : []
                if !apps.isEmpty || !ids.isEmpty { out.append(BrewCask(token: token, apps: apps, ids: ids)) }
            }
        }
        return out
    }

    private static func receiptArtifacts(_ file: URL) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: file),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        return root["uninstall_artifacts"] as? [[String: Any]] ?? []
    }

    /// `uninstall quit: "com.foo.app", pkgutil: "com.foo.app"`: each is one ID or a list.
    private static func receiptIDs(_ artifacts: [[String: Any]]) -> [String] {
        artifacts
            .flatMap { $0["uninstall"] as? [[String: Any]] ?? [] }
            .flatMap { step in
                ["quit", "pkgutil"].flatMap { key in (step[key] as? [String]) ?? (step[key] as? String).map { [$0] } ?? [] }
            }
    }

    private static func receiptApps(_ artifacts: [[String: Any]]) -> [String] {
        var out: [String] = []
        for artifact in artifacts {
            guard let app = artifact["app"] as? [Any] else { continue }
            // `app "Foo.app", target: "Bar.app"` installs it under the target's name.
            if let target = app.compactMap({ ($0 as? [String: Any])?["target"] as? String }).first {
                out.append((target as NSString).lastPathComponent)
            } else if let name = app.compactMap({ $0 as? String }).first {
                out.append((name as NSString).lastPathComponent)
            }
        }
        return out
    }

    /// A cask name as Homebrew allows it. Anything else is not put into a command.
    public static func isToken(_ s: String) -> Bool {
        guard let first = s.first, first.isASCII, first.isLetter || first.isNumber else { return false }
        return s.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || "@+._-".contains($0)) }
    }

    /// A cask Homebrew has a newer version of.
    public struct Outdated: Sendable, Equatable {
        /// The version on offer.
        public var current: String
        /// The version Homebrew remembers installing. The app may have updated itself since.
        public var installed: String?
    }

    /// What `brew outdated --cask --greedy --json=v2` printed, by cask name. Nil when the
    /// output is not that.
    public static func outdated(_ data: Data) -> [String: Outdated]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = root["casks"] as? [[String: Any]]
        else { return nil }
        // "1.2.3,456" is a version and a build: the version is what people read.
        func readable(_ s: String) -> String { s.split(separator: ",").first.map(String.init) ?? s }
        var out: [String: Outdated] = [:]
        for cask in casks {
            guard let name = cask["name"] as? String, let current = cask["current_version"] as? String else { continue }
            // Older versions of Homebrew print one version here, newer ones a list.
            let installed = (cask["installed_versions"] as? [String])?.last ?? cask["installed_versions"] as? String
            out[name] = Outdated(current: readable(current), installed: installed.map(readable))
        }
        return out
    }
}

// MARK: - The checker

/// Asks whether newer versions of the installed apps exist: the app's own Sparkle feed, the
/// App Store for apps with a receipt, Homebrew for casks. It only asks. Sauber never
/// installs another app's update.
///
/// A check that fails says so (`.unknown`); it never reads as "up to date".
public struct AppUpdateChecker: Sendable {
    /// What the checker needs to know about an app.
    public struct Subject: Sendable {
        public var appID: String
        public var name: String
        public var bundleID: String
        public var version: String
        public var build: String
        public var url: URL
        public var feedURL: URL?
        public var hasStoreReceipt: Bool

        public init(
            appID: String, name: String, bundleID: String, version: String, build: String, url: URL,
            feedURL: URL? = nil, hasStoreReceipt: Bool = false
        ) {
            self.appID = appID
            self.name = name
            self.bundleID = bundleID
            self.version = version
            self.build = build
            self.url = url
            self.feedURL = feedURL
            self.hasStoreReceipt = hasStoreReceipt
        }
    }

    public struct Result: Sendable {
        /// App ID → what is known.
        public var states: [String: AppUpdateState] = [:]
        /// App ID → who sells it, for apps the store answered about.
        public var sellers: [String: String] = [:]
    }

    /// Fetches an address. Nil means there is no network to use, and nothing is asked.
    public let fetch: (@Sendable (URL) async throws -> Data)?
    /// Runs `brew outdated` and returns what it printed. Nil when Homebrew is not installed.
    public let brewOutdated: (@Sendable () async -> Data?)?
    public let casks: [BrewCask]
    /// The App Store country to ask, as a two-letter code.
    public let country: String
    /// This Mac's macOS version, for feeds that list a minimum.
    public let systemVersion: String

    public init(
        fetch: (@Sendable (URL) async throws -> Data)?, brewOutdated: (@Sendable () async -> Data?)? = nil,
        casks: [BrewCask] = [], country: String = "us", systemVersion: String = AppUpdateChecker.currentSystemVersion
    ) {
        self.fetch = fetch
        self.brewOutdated = brewOutdated
        self.casks = casks
        self.country = country
        self.systemVersion = systemVersion
    }

    public static var currentSystemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    /// The cask that installed an app, by the app's file name, or for a cask that names no app
    /// by its bundle ID.
    public func cask(for appURL: URL, bundleID: String) -> BrewCask? {
        let name = appURL.lastPathComponent
        return casks.first { $0.apps.contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
            ?? casks.first { $0.ids.contains { $0.caseInsensitiveCompare(bundleID) == .orderedSame } }
    }

    public func check(_ subjects: [Subject]) async -> Result {
        let store = subjects.filter(\.hasStoreReceipt)
        let others = subjects.filter { !$0.hasStoreReceipt }
        let withCask = others.filter { cask(for: $0.url, bundleID: $0.bundleID) != nil }

        async let storeAnswer = checkStore(store)
        async let feedAnswer = checkFeeds(others.filter { $0.feedURL != nil })
        async let brewAnswer = checkBrew(withCask)
        let (fromStore, fromFeeds, fromBrew) = await (storeAnswer, feedAnswer, brewAnswer)

        var result = Result(states: fromStore.states, sellers: fromStore.sellers)
        for app in store where result.states[app.appID] == nil { result.states[app.appID] = .notChecked }
        for app in others {
            let feed = fromFeeds[app.appID], brew = fromBrew[app.appID]
            // The app's own updater is asked first. If it gives no answer and Homebrew
            // does, Homebrew's answer stands.
            switch (feed, brew) {
            case (.some(.upToDate), _), (.some(.available), _): result.states[app.appID] = feed
            case (_, .some(.upToDate)), (_, .some(.available)): result.states[app.appID] = brew
            default: result.states[app.appID] = feed ?? brew ?? .notChecked
            }
        }
        return result
    }

    // MARK: Sparkle

    private func checkFeeds(_ apps: [Subject]) async -> [String: AppUpdateState] {
        guard let fetch else { return [:] }
        var out: [String: AppUpdateState] = [:]
        // A handful at a time: enough to be quick, few enough not to look like a flood.
        var start = 0
        while start < apps.count {
            let batch = apps[start..<min(start + 8, apps.count)]
            start += 8
            await withTaskGroup(of: (String, AppUpdateState).self) { group in
                for app in batch {
                    group.addTask { (app.appID, await checkFeed(app, fetch: fetch)) }
                }
                for await (id, state) in group { out[id] = state }
            }
        }
        return out
    }

    private func checkFeed(_ app: Subject, fetch: @escaping @Sendable (URL) async throws -> Data) async -> AppUpdateState {
        guard let feed = app.feedURL else { return .notChecked }
        guard let answer = await Self.withDeadline(12, { try? await fetch(feed) }), let data = answer else {
            return .unknown(L("Its update feed did not answer"))
        }
        guard let items = Appcast.items(data) else { return .unknown(L("Its update feed could not be read")) }
        guard let latest = Appcast.latest(items, system: systemVersion) else {
            return .unknown(L("Its update feed lists no version for this Mac"))
        }
        let installed = app.build.isEmpty ? app.version : app.build
        guard VersionCompare.isNewer(latest.version, than: installed) else { return .upToDate }
        return .available(AppUpdate(
            id: app.appID, name: app.name, bundleID: app.bundleID, installedVersion: app.version,
            availableVersion: latest.shortVersion ?? latest.version, channel: .sparkle, action: .openApp(app.url)))
    }

    // MARK: App Store

    private func checkStore(_ apps: [Subject]) async -> Result {
        var result = Result()
        guard let fetch, !apps.isEmpty else { return result }
        var start = 0
        while start < apps.count {
            let batch = Array(apps[start..<min(start + 20, apps.count)])
            start += 20
            var listings = await lookup(batch.map(\.bundleID), fetch: fetch)
            // If asking about several at once finds nothing at all, ask one by one.
            if let all = listings, all.isEmpty, batch.count > 1 {
                var single: [StoreListing] = []
                var failed = false
                for app in batch {
                    if let one = await lookup([app.bundleID], fetch: fetch) { single += one } else { failed = true }
                }
                listings = failed && single.isEmpty ? nil : single
            }
            for app in batch {
                guard let listings else {
                    result.states[app.appID] = .unknown(L("The App Store did not answer"))
                    continue
                }
                guard let listing = listings.first(where: { $0.bundleID.caseInsensitiveCompare(app.bundleID) == .orderedSame }) else {
                    result.states[app.appID] = .unknown(L("Not found in the App Store for this country"))
                    continue
                }
                if let seller = listing.seller, !seller.isEmpty { result.sellers[app.appID] = seller }
                // The same number on every device is the newest one. A different one says
                // nothing about the Mac app, which may come out later or not at all.
                if !listing.isMac {
                    result.states[app.appID] = VersionCompare.compare(listing.version, app.version) == .orderedSame
                        ? .upToDate : .unknown(L("The App Store gives only the version of its iPhone app"))
                    continue
                }
                if VersionCompare.isNewer(listing.version, than: app.version), let page = listing.pageURL {
                    result.states[app.appID] = .available(AppUpdate(
                        id: app.appID, name: app.name, bundleID: app.bundleID, installedVersion: app.version,
                        availableVersion: listing.version, channel: .appStore, action: .appStore(page)))
                } else {
                    result.states[app.appID] = .upToDate
                }
            }
        }
        return result
    }

    private func lookup(_ bundleIDs: [String], fetch: @escaping @Sendable (URL) async throws -> Data) async -> [StoreListing]? {
        guard let url = StoreLookup.url(bundleIDs: bundleIDs, country: country),
              let answer = await Self.withDeadline(12, { try? await fetch(url) }), let data = answer
        else { return nil }
        return StoreLookup.listings(data)
    }

    // MARK: Homebrew

    private func checkBrew(_ apps: [Subject]) async -> [String: AppUpdateState] {
        guard let brewOutdated, !apps.isEmpty else { return [:] }
        let answer = await Self.withDeadline(60) { await brewOutdated() }
        let outdated = (answer ?? nil).flatMap(BrewCasks.outdated)
        var out: [String: AppUpdateState] = [:]
        for app in apps {
            guard let cask = cask(for: app.url, bundleID: app.bundleID) else { continue }
            guard let outdated else {
                out[app.appID] = .unknown(L("Homebrew did not answer"))
                continue
            }
            if let offer = outdated[cask.token], !Self.hasUpdatedItself(app, past: offer) {
                out[app.appID] = .available(AppUpdate(
                    id: app.appID, name: app.name, bundleID: app.bundleID, installedVersion: app.version,
                    availableVersion: offer.current, channel: .homebrew, action: .brew("brew upgrade --cask \(cask.token)")))
            } else {
                out[app.appID] = .upToDate
            }
        }
        return out
    }

    /// Many apps Homebrew installed update themselves, and Homebrew goes on listing them as
    /// outdated. What counts is the version of the app that is there.
    static func hasUpdatedItself(_ app: Subject, past offer: BrewCasks.Outdated) -> Bool {
        guard offer.current != "latest", !app.version.isEmpty else { return false }
        switch VersionCompare.compare(app.version, offer.current) {
        case .orderedDescending: return true
        case .orderedAscending: return false
        // The same version: a new build of it, unless Homebrew installed an older version.
        case .orderedSame: return offer.installed.map { VersionCompare.compare($0, app.version) != .orderedSame } ?? false
        }
    }

    // MARK: Plumbing

    /// Runs `work`, giving up after `seconds`. Nil means it took too long.
    static func withDeadline<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Fetches over HTTPS with short timeouts, no cookies and no cache.
    public static func liveFetch() -> @Sendable (URL) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = ["User-Agent": "Sauber/\(AppInfo.version)"]
        let session = URLSession(configuration: config)
        return { url in
            guard url.scheme?.lowercased() == "https" else { throw URLError(.unsupportedURL) }
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            guard data.count <= 16_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
            return data
        }
    }

    /// Asks Homebrew which casks are outdated. It lists; it does not upgrade, and Homebrew
    /// is told not to update itself first.
    public static func liveBrewOutdated(_ env: SystemEnvironment) -> (@Sendable () async -> Data?)? {
        guard let brew = env.tool("brew") else { return nil }
        return {
            var environment = ProcessRunner.defaultEnvironment
            environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
            environment["HOMEBREW_NO_ANALYTICS"] = "1"
            environment["HOMEBREW_NO_ENV_HINTS"] = "1"
            let output = try? await ProcessRunner.run(
                brew, ["outdated", "--cask", "--greedy", "--json=v2"], environment: environment, timeout: 45)
            return output?.stdout
        }
    }
}
