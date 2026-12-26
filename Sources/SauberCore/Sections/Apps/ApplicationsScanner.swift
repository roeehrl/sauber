import Darwin
import Foundation

/// The questions the scanner asks of the running system, as closures, so tests can answer
/// them from fixtures: nothing here is ever asked of the real Mac in a test or in the demo.
public struct ApplicationsProbes: Sendable {
    /// When Spotlight last saw the app opened.
    public var lastUsed: @Sendable (URL) -> Date?
    /// When the app arrived on this Mac.
    public var dateAdded: @Sendable (URL) -> Date?
    /// Who signed the app.
    public var signature: @Sendable (URL) -> AppSigner?
    /// Whether macOS knows an app with this bundle ID anywhere.
    public var isRegistered: @Sendable (String) -> Bool
    /// Fetches an address for the update check. Nil: no network is used.
    public var fetch: (@Sendable (URL) async throws -> Data)?
    /// Runs `brew outdated`. Nil: Homebrew is not asked.
    public var brewOutdated: (@Sendable () async -> Data?)?
    /// Whether macOS lets Sauber read other apps' containers.
    public var access: @Sendable () -> AccessProbe.Result
    /// The App Store country, as a two-letter code.
    public var country: String
    /// Sauber's own app, which is never offered for removal.
    public var ownBundle: URL?

    public init(
        lastUsed: @escaping @Sendable (URL) -> Date? = { _ in nil },
        dateAdded: @escaping @Sendable (URL) -> Date? = { _ in nil },
        signature: @escaping @Sendable (URL) -> AppSigner? = { _ in nil },
        isRegistered: @escaping @Sendable (String) -> Bool = { _ in false },
        fetch: (@Sendable (URL) async throws -> Data)? = nil,
        brewOutdated: (@Sendable () async -> Data?)? = nil,
        access: @escaping @Sendable () -> AccessProbe.Result = { .unknown },
        country: String = "us",
        ownBundle: URL? = nil
    ) {
        self.lastUsed = lastUsed
        self.dateAdded = dateAdded
        self.signature = signature
        self.isRegistered = isRegistered
        self.fetch = fetch
        self.brewOutdated = brewOutdated
        self.access = access
        self.country = country
        self.ownBundle = ownBundle
    }

    /// Answers nothing: no Spotlight, no signatures, no network. For fixtures and the demo.
    public static let offline = ApplicationsProbes()

    /// The real Mac.
    public static func live(_ env: SystemEnvironment) -> ApplicationsProbes {
        ApplicationsProbes(
            lastUsed: AppBundleReader.lastUsed,
            dateAdded: AppBundleReader.dateAdded,
            signature: AppBundleReader.signature,
            isRegistered: AppBundleReader.isRegistered,
            fetch: AppUpdateChecker.liveFetch(),
            brewOutdated: AppUpdateChecker.liveBrewOutdated(env),
            access: { AccessProbe.fullDiskAccess(env) },
            country: Locale.current.region?.identifier.lowercased() ?? "us",
            ownBundle: AppInfo.appBundleURL)
    }

    /// Live on the real startup disk; silent everywhere else.
    public static func standard(for env: SystemEnvironment) -> ApplicationsProbes {
        env.isRealRoot && !env.isDemo ? live(env) : offline
    }
}

/// Reads the apps on this Mac, what belongs to each, what was left behind by apps that are
/// gone, and which apps have a newer version. It only reads.
public struct ApplicationsScanner: Sendable {
    public let context: AppContext
    public let probes: ApplicationsProbes

    /// The folders apps are looked for in. Only what is directly inside counts.
    public static let folders = ["/Applications", "/Applications/Utilities", "~/Applications"]
    /// An app not opened for this many months is "unused".
    public static let unusedAfterMonths = 6

    public init(context: AppContext) {
        self.init(context: context, probes: .standard(for: context.env))
    }

    public init(context: AppContext, probes: ApplicationsProbes) {
        self.context = context
        self.probes = probes
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> ApplicationsReport {
        if context.isDemo { return .demo() }
        let env = context.env
        let now = env.now()

        progress(L("Reading the Applications folders"))
        var seen = Set<String>()
        let infos = Self.folders
            .flatMap { AppBundleReader.bundles(in: env.expand($0)) }
            .filter { seen.insert($0.standardizedFileURL.path).inserted }
            .compactMap(AppBundleReader.info)

        let helperInstalled = await context.helper.status() == .installed
        let exclusions = context.settings.value.exclusions
        let access = probes.access()
        let index = LibraryIndex(env: env, readGuardedFolders: access != .missing)
        let footprint = AppFootprint(
            env: env, index: index, exclusions: exclusions, includeSystem: helperInstalled,
            readContainers: access != .missing)
        let running = Set(env.runningBundleIDs().map { $0.lowercased() })
        let casks = BrewCasks.installed(env)
        let checker = AppUpdateChecker(
            fetch: probes.fetch, brewOutdated: probes.brewOutdated, casks: casks, country: probes.country)
        let cutoff = Calendar.current.date(byAdding: .month, value: -Self.unusedAfterMonths, to: now) ?? now

        // Measuring is the slow part (Xcode alone is half a million files), so a few apps
        // are measured at a time.
        var apps = [InstalledApp?](repeating: nil, count: infos.count)
        await withTaskGroup(of: (Int, InstalledApp).self) { group in
            var next = 0
            let width = 6
            while next < min(width, infos.count) {
                let i = next
                group.addTask { (i, describe(infos[i], footprint: footprint, checker: checker, running: running, cutoff: cutoff)) }
                next += 1
            }
            for await (i, app) in group {
                apps[i] = app
                progress(L("Measured \(app.name)"))
                if next < infos.count, !Task.isCancelled {
                    let j = next
                    group.addTask { (j, describe(infos[j], footprint: footprint, checker: checker, running: running, cutoff: cutoff)) }
                    next += 1
                }
            }
        }
        var found = apps.compactMap { $0 }
        // Apps deeper down are not listed, but what they use is not up for removal either.
        let deeper = AppBundleReader.allBundles(env)
            .filter { !seen.contains($0.standardizedFileURL.path) }
            .compactMap(AppBundleReader.info)
        Self.markShared(&found, others: deeper.map { info in
            OtherApp(url: info.url, bundleID: info.bundleID,
                     paths: footprint.locate(info).filter { $0.kind != .bundle }.flatMap(\.paths))
        })

        progress(L("Looking for leftovers of removed apps"))
        let leftovers = Task.isCancelled ? [] : LeftoverFinder(
            env: env, index: index, exclusions: exclusions, readContainers: access != .missing,
            isRegistered: probes.isRegistered
        ).find(installed: (infos + deeper).map(\.bundleID) + AppBundleReader.componentIDs(env), running: running)

        if !Task.isCancelled, env.edition.has(.appUpdates), probes.fetch != nil || probes.brewOutdated != nil {
            progress(L("\(found.count) apps read · checking for updates"))
            let byID = Dictionary(infos.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
            let subjects = found.filter { $0.protection == nil }.compactMap { app -> AppUpdateChecker.Subject? in
                guard let info = byID[app.id] else { return nil }
                return AppUpdateChecker.Subject(
                    appID: app.id, name: app.name, bundleID: app.bundleID, version: app.version, build: app.build,
                    url: app.url, feedURL: info.feedURL, hasStoreReceipt: info.hasStoreReceipt)
            }
            let result = await checker.check(subjects)
            for i in found.indices {
                if let state = result.states[found[i].id] { found[i].update = state }
                // The store signs the apps it sells, so the certificate does not name the
                // maker. The store's answer does.
                if found[i].vendor == "Mac App Store", let seller = result.sellers[found[i].id] {
                    found[i].vendor = AppBundleReader.shortCompany(seller)
                }
            }
        }

        let hasAccessToAsk = env.edition.has(.fullDiskAccess)
        var notes = index.unreadable.map { hasAccessToAsk ? L("\($0) could not be read without Full Disk Access.") : L("\($0) could not be read.") }
        if access == .missing, !hasAccessToAsk {
            notes.append(L("macOS keeps other apps' own data in ~/Library/Containers from an app of the App Store, so the sizes here leave it out."))
        } else if access == .missing {
            notes.append(L("Without Full Disk Access, app data in ~/Library/Containers and files in ~/Documents were not read."))
        }
        return .build(apps: found, leftovers: leftovers, scanned: now, helperInstalled: helperInstalled, notes: notes)
    }

    /// Everything about one app. This is where the disk is read.
    private func describe(
        _ info: AppBundleInfo, footprint: AppFootprint, checker: AppUpdateChecker, running: Set<String>, cutoff: Date
    ) -> InstalledApp {
        let signature = probes.signature(info.url)
        let installed = probes.dateAdded(info.url)
        let isRunning = running.contains(info.bundleID.lowercased())
        let protection = Self.protection(
            info, env: context.env, ownBundle: probes.ownBundle, exclusions: footprint.exclusions)
        let parts = footprint.parts(for: info)

        // Spotlight only notes an app the user opened by hand. One that starts at login, or
        // is opened by another app, never gets a date. So two more signs count: the app is
        // open right now, or it has written to its own data.
        let wrote = parts.filter { $0.isAppData && !$0.needsHelper }.compactMap(\.changed).max()
        let lastOpened = [probes.lastUsed(info.url), isRunning ? context.env.now() : nil, wrote].compactMap { $0 }.max()
        // An app that was never opened counts from the day it arrived. With no date at all
        // there is nothing to go on, and it is not called unused.
        let lastSign = [lastOpened, installed].compactMap { $0 }.max()
        let source: AppSource = info.hasStoreReceipt ? .appStore : (checker.cask(for: info.url, bundleID: info.bundleID) != nil ? .homebrew : .direct)

        return InstalledApp(
            id: info.url.path, name: info.name, bundleID: info.bundleID, version: info.version, build: info.build,
            vendor: AppBundleReader.vendor(bundleID: info.bundleID, hasStoreReceipt: info.hasStoreReceipt, signature: signature),
            teamID: signature?.teamID, source: source, url: info.url, lastOpened: lastOpened, installed: installed,
            isRunning: isRunning,
            isUnused: protection == nil && !isRunning && (lastSign.map { $0 < cutoff } ?? false),
            protection: protection, parts: parts, needsAdministrator: access(info.url.path, W_OK) != 0)
    }

    /// Why an app is never offered for removal, or nil when it may be.
    ///
    /// Apple's own apps are left alone unless the App Store installed them: iMovie and
    /// GarageBand come and go like any other app, Safari does not.
    public static func protection(
        _ info: AppBundleInfo, env: SystemEnvironment, ownBundle: URL? = nil, exclusions: [String] = []
    ) -> String? {
        if info.bundleID.caseInsensitiveCompare(AppInfo.bundleID) == .orderedSame { return L("This is Sauber") }
        if let ownBundle, ownBundle.standardizedFileURL.path == info.url.standardizedFileURL.path { return L("This is Sauber") }
        if env.isRealRoot, info.url.resolvingSymlinksInPath().path.hasPrefix("/System/") { return L("Part of macOS") }
        if AppBundleReader.isAppleID(info.bundleID), !info.hasStoreReceipt { return L("An Apple app from outside the App Store") }
        if AppFootprint.touchesExclusion(info.url, exclusions, env) { return L("Excluded in Settings") }
        return nil
    }

    /// An installed app that is not in the list, and what it keeps in the user's folders.
    struct OtherApp {
        var url: URL
        var bundleID: String
        var paths: [URL]
    }

    /// Two copies of an app share one set of data. Removing the data with one copy would
    /// take it from the other, so anything claimed twice is kept.
    static func markShared(_ apps: inout [InstalledApp], others: [OtherApp] = []) {
        var elsewhere: [String: URL] = [:]
        for other in others {
            for path in other.paths { elsewhere[path.standardizedFileURL.path] = other.url }
        }
        var owners: [String: [Int]] = [:]
        for (i, app) in apps.enumerated() {
            for part in app.parts where part.kind != .bundle {
                for path in part.paths { owners[path.standardizedFileURL.path, default: []].append(i) }
            }
        }
        var ids: [String: Int] = [:]
        for id in apps.map(\.bundleID) + others.map(\.bundleID) { ids[id.lowercased(), default: 0] += 1 }
        for i in apps.indices {
            apps[i].hasOtherCopy = (ids[apps[i].bundleID.lowercased()] ?? 0) > 1
            for p in apps[i].parts.indices where apps[i].parts[p].kind != .bundle {
                let paths = apps[i].parts[p].paths.map(\.standardizedFileURL.path)
                let listed = paths.flatMap { owners[$0] ?? [] }.first { $0 != i }.map { apps[$0].url }
                guard let other = listed ?? paths.lazy.compactMap({ elsewhere[$0] }).first else { continue }
                apps[i].parts[p].blocked = L("Also used by \(other.lastPathComponent) in \(other.deletingLastPathComponent().lastPathComponent)")
                apps[i].parts[p].selected = false
            }
        }
    }
}
