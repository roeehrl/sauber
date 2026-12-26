import Darwin
import Foundation

/// Places that are spoken for: by another kind of junk, by another section, or because the
/// user excluded them. A row never covers a place in here, nor anything below one. Mac disks
/// ignore case by default, so paths are compared without it.
public struct SystemJunkClaims: Sendable {
    /// Lowercased.
    public private(set) var paths: Set<String> = []

    public init(_ urls: [URL] = []) {
        for url in urls { add(url) }
    }

    public mutating func add(_ url: URL) {
        paths.insert(Self.key(url))
    }

    private static func key(_ url: URL) -> String {
        url.standardizedFileURL.path.lowercased()
    }

    public func adding(_ urls: [URL]) -> SystemJunkClaims {
        var copy = self
        for url in urls { copy.add(url) }
        return copy
    }

    /// The place itself is claimed, or it lies inside a claimed place.
    public func covers(_ url: URL) -> Bool {
        let p = Self.key(url)
        return paths.contains { p == $0 || p.hasPrefix($0 + "/") }
    }

    /// Something inside the place is claimed.
    public func reachInto(_ url: URL) -> Bool {
        let p = Self.key(url) + "/"
        return paths.contains { $0.hasPrefix(p) }
    }

    /// The pieces of `url` that are free to remove: the place itself when nothing in it is
    /// claimed, otherwise its children, each broken up the same way.
    public func freeParts(of url: URL, depth: Int = 0) -> [URL] {
        if covers(url) { return [] }
        guard reachInto(url) else { return [url] }
        // Too deep to keep splitting: leave the whole place alone rather than risk
        // removing something that is claimed.
        guard depth < 12, FSScan.isFolder(url) else { return [] }
        return FSScan.children(url)
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .flatMap { freeParts(of: $0, depth: depth + 1) }
    }
}

/// What the scanner works out once, before it measures anything: which apps are installed
/// and running, what the user excluded, and which folders belong to which kind.
public struct SystemJunkSurvey: Sendable {
    /// An updater's folder found below `~/Library/Caches`, as a rule with the words for
    /// its row.
    public struct Updater: Sendable {
        public var rule: Rule
        public var title: String
        public var what: String
    }

    public var apps: SystemJunkApps
    public var running: Set<String>
    public var settings: SauberSettings
    /// What the user excluded in Settings.
    public var exclusions: SystemJunkClaims
    /// Exclusions plus every folder the browser and updater kinds list, so the app cache
    /// kind does not list them a second time.
    public var claims: SystemJunkClaims
    public var updaters: [Updater]
    /// The per-user cache folder, where the thumbnail cache is. Nil when it is not known.
    public var userCacheDirectory: URL?
}

/// Looks for logs, caches and updater leftovers. Reads only: nothing is opened, changed or
/// removed, and no tool is started.
public struct SystemJunkScanner: Sendable {
    public let context: AppContext
    /// The per-user cache folder (`getconf DARWIN_USER_CACHE_DIR`). Leave nil to ask the
    /// system; tests point it at a folder of fixtures.
    public var userCacheDirectory: URL?
    /// Lists the command lines of running programs, or nil when it cannot. Tests replace it.
    var runningCommands: @Sendable () async -> [String]?

    public init(context: AppContext) {
        self.init(context: context, userCacheDirectory: nil)
    }

    public init(context: AppContext, userCacheDirectory: URL?) {
        self.context = context
        self.userCacheDirectory = userCacheDirectory
        self.runningCommands = { await InUse.runningCommands(context.env) }
    }

    private var env: SystemEnvironment { context.env }

    // MARK: - The whole scan

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> SystemJunkReport {
        if context.isDemo { return .demo() }
        let survey = await survey()
        var kinds: [SystemJunkKind] = []
        for id in SystemJunkKindID.allCases {
            if Task.isCancelled { break }
            progress(activity(id, survey: survey))
            kinds.append(await scan(id, survey: survey))
        }
        return await report(kinds: kinds, survey: survey)
    }

    /// What is being looked at while a kind is measured, as a path.
    public func activity(_ kind: SystemJunkKindID, survey: SystemJunkSurvey) -> String {
        switch kind {
        case .logs: "~/Library/Logs"
        case .appCaches: "~/Library/Caches"
        case .updaterLeftovers: "~/Library/Caches/Homebrew/downloads"
        case .browserCaches: "~/Library/Caches/com.apple.Safari"
        case .thumbnailCaches:
            survey.userCacheDirectory.map { env.display($0.appendingPathComponent(SystemJunkRules.thumbnailCacheFolders[0])) }
                ?? "Quick Look thumbnails"
        }
    }

    // MARK: - Survey

    /// Lists what is installed and which folders belong to which kind. Measures nothing.
    public func survey() async -> SystemJunkSurvey {
        let settings = context.settings.value
        let running = env.runningBundleIDs()
        let apps = SystemJunkApps.installed(env)
        let exclusions = SystemJunkClaims(settings.exclusions.map { env.expand($0) })
        let updaters = foundUpdaters(apps: apps, running: running)

        var claimed: [URL] = []
        for rule in SystemJunkRules.browsers + SystemJunkRules.fixedUpdaters + updaters.map(\.rule) {
            claimed += folders(of: rule)
        }
        return SystemJunkSurvey(
            apps: apps, running: running, settings: settings, exclusions: exclusions,
            claims: exclusions.adding(claimed), updaters: updaters,
            userCacheDirectory: env.isDemo ? nil : (userCacheDirectory ?? (env.isRealRoot ? Self.darwinUserCacheDirectory() : nil)))
    }

    /// The places a rule names.
    private func folders(of rule: Rule) -> [URL] {
        rule.targets.map {
            switch $0 {
            case .path(let raw), .children(let raw): env.expand(raw)
            }
        }
    }

    /// The updater folders below `~/Library/Caches`: Sparkle's inside an app's cache,
    /// Squirrel's "<bundle ID>.ShipIt" and electron-updater's "<name>-updater".
    private func foundUpdaters(apps: SystemJunkApps, running: Set<String>) -> [SystemJunkSurvey.Updater] {
        var out: [SystemJunkSurvey.Updater] = []
        let caches = env.expand("~/Library/Caches")
        for child in FSScan.children(caches).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = child.lastPathComponent
            guard !name.hasPrefix("."), FSScan.isFolder(child) else { continue }

            if name.hasSuffix(SystemJunkRules.squirrelSuffix) {
                let owner = String(name.dropLast(SystemJunkRules.squirrelSuffix.count))
                guard !owner.isEmpty else { continue }
                out.append(.init(
                    rule: SystemJunkRules.squirrel(folder: env.display(child), owners: [apps.bundleIDs[owner.lowercased()] ?? owner]),
                    title: apps.name(owner), what: "Staged update"))
                continue
            }
            if name.hasSuffix(SystemJunkRules.electronUpdaterSuffix) {
                let owners = apps.owners(ofUpdaterFolder: name, running: running)
                let stem = String(name.dropLast(SystemJunkRules.electronUpdaterSuffix.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
                out.append(.init(
                    rule: SystemJunkRules.electronUpdater(folder: env.display(child), owners: owners),
                    title: owners.first.map(apps.name) ?? (stem.isEmpty ? name : stem), what: "Downloaded update"))
                continue
            }
            let sparkle = child.appendingPathComponent(SystemJunkRules.sparkleFolderName)
            if FSScan.isFolder(sparkle) {
                out.append(.init(
                    rule: SystemJunkRules.sparkle(folder: env.display(sparkle), owners: apps.owners(ofCacheFolder: name, running: running)),
                    title: apps.installedName(name) ?? name, what: "Sparkle update files"))
            }
        }
        return out
    }

    /// `getconf DARWIN_USER_CACHE_DIR`, asked of the system directly.
    static func darwinUserCacheDirectory() -> URL? {
        let size = confstr(_CS_DARWIN_USER_CACHE_DIR, nil, 0)
        guard size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, size) > 1 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL : nil
    }

    // MARK: - One kind

    /// Measures one kind. Rows come back largest first, small ones folded into one row,
    /// rows that are held back by an open app last.
    public func scan(_ kind: SystemJunkKindID, survey: SystemJunkSurvey) async -> SystemJunkKind {
        guard !context.isDemo else { return SystemJunkReport.demo()[kind] }
        let rows: [SystemJunkItem]
        switch kind {
        case .logs:
            rows = fold(await logRows(survey), kind: .logs, folder: "~/Library/Logs", noun: "logs", things: "log files and folders")
        case .appCaches:
            rows = fold(await appCacheRows(survey), kind: .appCaches, folder: "~/Library/Caches", noun: "caches", things: "cache folders and files")
        case .updaterLeftovers:
            rows = fold(await updaterRows(survey), kind: .updaterLeftovers, folder: "~/Library/Caches", noun: "items", things: "updater folders")
        case .browserCaches:
            rows = Self.ordered(await browserRows(survey))
        case .thumbnailCaches:
            rows = await thumbnailRows(survey)
        }
        return SystemJunkKind(id: kind, items: rows)
    }

    /// One row in the making: the rules that measure it and the words it is shown with.
    private struct Candidate {
        var id: String
        var title: String
        var evidence: String
        var what: String
        /// The folders or files the row stands for.
        var places: [URL]
        var rules: [Rule]
    }

    /// Rules that remove `url` for `rule` without touching anything claimed inside it. A
    /// folder is emptied and kept, so an app that is running still finds it; a file is
    /// removed. All of them carry `id`, so their results can be gathered into one row.
    private func rules(
        for url: URL, from rule: Rule, id: String, claims: SystemJunkClaims, owners: [String]? = nil
    ) -> [Rule] {
        guard isWhereItSays(url) else { return [] }
        return claims.freeParts(of: url).map { part in
            var r = rule
            r.id = id
            r.targets = [.path(env.display(part))]
            if !rule.method.isCommand { r.method = FSScan.isFolder(part) ? .deleteContents : .delete }
            if let owners { r.requiresClosedApps = owners }
            return r
        }
    }

    /// Whether a path below home leads to the place it names: neither it nor a folder on the
    /// way is a link. A link in a cache folder was put there by someone, and what it leads to
    /// ("~/Library/Caches/Vendor" → "~/Documents") is not a cache.
    func isWhereItSays(_ url: URL) -> Bool {
        let place = url.standardizedFileURL
        guard !FSScan.isSymlink(place) else { return false }
        let home = env.home.path
        guard place.path.hasPrefix(home + "/") else { return true }
        let below = place.path.dropFirst(home.count).split(separator: "/").dropLast()
        var folder = env.home
        for part in below {
            folder.appendPathComponent(String(part))
            if FSScan.isSymlink(folder) { return false }
        }
        return true
    }

    /// Why a place is never junk, whatever its name says: someone's repository is checked out
    /// in it, or a browser profile is kept there. The browsers' own cache folders are only
    /// searched for profiles.
    static func reasonToKeep(_ url: URL, kind: SystemJunkKindID) -> String? {
        if kind != .browserCaches, FolderContents.holdsRepository(url) { return SystemJunkItem.holdsRepository }
        return FolderContents.holdsBrowserProfile(url) ? SystemJunkItem.holdsProfile : nil
    }

    /// Measures the candidates, all at once, and makes a row of each that has something in
    /// it. A row held back by an open app says which app.
    private func rows(_ kind: SystemJunkKindID, _ candidates: [Candidate], _ survey: SystemJunkSurvey) async -> [SystemJunkItem] {
        let evaluator = RuleEvaluator(env: env, exclusions: survey.settings.exclusions)
        let found = await evaluator.evaluate(candidates.flatMap(\.rules))
        let byRule = Dictionary(grouping: found, by: \.ruleID)
        return candidates.compactMap { c in
            guard let parts = byRule[c.id], !parts.isEmpty else { return nil }
            var row = SystemJunkItem(
                id: c.id, kind: kind, title: c.title, evidence: c.evidence, what: c.what, places: c.places, parts: parts)
            if let open = row.requiresClosedApps.first(where: { survey.running.contains($0) }) {
                row.blocked = "\(appName(open, rowTitle: row.title, survey.apps)) is open"
            }
            // The whole place is looked at, not only the parts of it that are free to remove.
            if row.source == .files, let reason = c.places.lazy.compactMap({ Self.reasonToKeep($0, kind: kind) }).first {
                row.blocked = reason
            }
            if row.blocked != nil { row.selected = false }
            return row
        }
    }

    /// The name to call an open app by. An app that is not in the usual folders is called
    /// by the name of the folder that was tied to it, when that reads like a name.
    private func appName(_ bundleID: String, rowTitle: String, _ apps: SystemJunkApps) -> String {
        if let name = apps.installedName(bundleID) ?? SystemJunkApps.wellKnown[bundleID] { return name }
        return SystemJunkApps.looksLikeBundleID(rowTitle) || rowTitle.isEmpty ? apps.name(bundleID) : rowTitle
    }

    private func visibleChildren(_ folder: URL) -> [URL] {
        FSScan.children(folder)
            .filter { !$0.lastPathComponent.hasPrefix(".") && !FSScan.isSymlink($0) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    // MARK: Logs

    private func logRows(_ survey: SystemJunkSurvey) async -> [SystemJunkItem] {
        let rule = SystemJunkRules.logs
        var candidates: [Candidate] = []
        for folder in folders(of: rule) {
            for child in visibleChildren(folder) {
                let name = child.lastPathComponent
                let id = "\(rule.id):\(name)"
                candidates.append(Candidate(
                    id: id, title: name, evidence: env.display(child),
                    what: FSScan.isFolder(child) ? "Folder of log files" : "Log file", places: [child],
                    // Logs of an app that is open are held back like its cache.
                    rules: rules(
                        for: child, from: rule, id: id, claims: survey.exclusions,
                        owners: survey.apps.owners(ofCacheFolder: name, running: survey.running))))
            }
        }
        return await rows(.logs, candidates, survey)
    }

    // MARK: App caches

    private func appCacheRows(_ survey: SystemJunkSurvey) async -> [SystemJunkItem] {
        let rule = SystemJunkRules.appCaches
        var candidates: [Candidate] = []
        for folder in folders(of: rule) {
            for child in visibleChildren(folder) {
                let name = child.lastPathComponent
                guard !SystemJunkRules.isLeftOutOfAppCaches(name), !survey.claims.covers(child) else { continue }
                let id = "\(rule.id):\(name)"
                let owners = survey.apps.owners(ofCacheFolder: name, running: survey.running)
                // Inside a folder several apps share ("Google"), the Developer section's
                // caches are left out as well.
                let parts = rules(for: child, from: rule, id: id, claims: survey.claims, owners: owners).filter { r in
                    guard case .path(let raw)? = r.targets.first else { return false }
                    let part = env.expand(raw)
                    if part.standardizedFileURL.path == child.standardizedFileURL.path { return true }
                    return !SystemJunkRules.isLeftOutOfAppCaches(part.lastPathComponent, inVendorFolder: true)
                }
                candidates.append(Candidate(
                    id: id, title: survey.apps.installedName(name) ?? name, evidence: env.display(child),
                    what: FSScan.isFolder(child) ? "Cache folder" : "Cache file", places: [child], rules: parts))
            }
        }
        let now = env.now()
        return await rows(.appCaches, candidates, survey).map { row in
            !survey.apps.hasInstalled(row.requiresClosedApps) && Self.isFresh(row.modified, now: now)
                ? held(row, Self.inUseReason) : row
        }
    }

    // MARK: Browser caches

    private func browserRows(_ survey: SystemJunkSurvey) async -> [SystemJunkItem] {
        let candidates = SystemJunkRules.browsers.map { rule in
            let places = folders(of: rule).filter { FSScan.exists($0) }
            return Candidate(
                id: rule.id, title: rule.title, evidence: places.first.map(env.display) ?? "", what: "Browser cache",
                places: places, rules: places.flatMap { rules(for: $0, from: rule, id: rule.id, claims: survey.exclusions) })
        }
        return await rows(.browserCaches, candidates, survey)
    }

    // MARK: Updater leftovers

    private func updaterRows(_ survey: SystemJunkSurvey) async -> [SystemJunkItem] {
        var candidates: [Candidate] = []
        for rule in SystemJunkRules.fixedUpdaters {
            let places = folders(of: rule).filter { FSScan.exists($0) }
            candidates.append(Candidate(
                id: rule.id, title: rule.title, evidence: places.first.map(env.display) ?? "",
                what: rule.id == SystemJunkRules.homebrewDownloads.id ? "Downloaded package archives" : "Downloaded update",
                places: places, rules: places.flatMap { rules(for: $0, from: rule, id: rule.id, claims: survey.exclusions) }))
        }
        for found in survey.updaters {
            let places = folders(of: found.rule)
            candidates.append(Candidate(
                id: found.rule.id, title: found.title, evidence: places.first.map(env.display) ?? "", what: found.what,
                places: places, rules: places.flatMap { rules(for: $0, from: found.rule, id: found.rule.id, claims: survey.exclusions) }))
        }
        let now = env.now()
        return await rows(.updaterLeftovers, candidates, survey).map { row in
            row.paths.contains { Self.isFresh(Self.lastChange(in: $0), now: now) } ? held(row, Self.updatingReason) : row
        }
    }

    static let updatingReason = "Changed a moment ago. An update may be running"
    static let inUseReason = "Changed a moment ago. Something may be using it"

    /// Changed so recently that whoever changed it may not be done.
    static func isFresh(_ changed: Date?, now: Date) -> Bool {
        guard let changed else { return false }
        return now.timeIntervalSince(changed) < SystemJunkRules.quietSeconds
    }

    /// When anything in the place last changed, folders included: what an updater unpacks
    /// keeps the dates it had in the archive, but the folders it is put in are touched.
    static func lastChange(in url: URL) -> Date? {
        var newest: Date?
        FSScan.walk(url) { entry in
            if entry.kind == .file || entry.kind == .folder { newest = max(newest ?? entry.modified, entry.modified) }
            return .proceed
        }
        return newest
    }

    /// The row, held back for `reason` unless it already is for another.
    private func held(_ row: SystemJunkItem, _ reason: String) -> SystemJunkItem {
        guard row.blocked == nil else { return row }
        var row = row
        row.blocked = reason
        row.selected = false
        return row
    }

    // MARK: Thumbnail caches

    /// The thumbnail cache, if this Mac has one. macOS seals the folder on current
    /// versions: it is listed in its parent but cannot even be looked at, so it counts as
    /// there when the parent names it.
    private func thumbnailCache(_ survey: SystemJunkSurvey) -> URL? {
        guard let base = survey.userCacheDirectory else { return nil }
        return SystemJunkRules.thumbnailCacheFolders
            .map { base.appendingPathComponent($0) }
            .first { folder in
                FSScan.isFolder(folder) || FSScan.children(folder.deletingLastPathComponent())
                    .contains { $0.lastPathComponent == folder.lastPathComponent }
            }
    }

    private func thumbnailRows(_ survey: SystemJunkSurvey) async -> [SystemJunkItem] {
        guard let folder = thumbnailCache(survey), FSScan.isReadable(folder), !survey.exclusions.covers(folder) else { return [] }
        let rule = SystemJunkRules.thumbnails(path: env.display(folder))
        let candidate = Candidate(
            id: rule.id, title: rule.title, evidence: rule.method.commandLine ?? env.display(folder),
            what: "Quick Look thumbnail cache", places: [folder], rules: [rule])
        return await rows(.thumbnailCaches, [candidate], survey).map { row in
            missingTool(row).map { held(row, $0) } ?? row
        }
    }

    /// Why a row that is cleaned by a tool cannot be, if the tool is missing.
    private func missingTool(_ row: SystemJunkItem) -> String? {
        for part in row.parts {
            guard case .command(let tool, _) = part.method else { continue }
            if !CleanEngine.allowedTools.contains(tool) || env.tool(tool) == nil { return "\(tool) was not found" }
        }
        return nil
    }

    // MARK: - Shaping the rows

    /// Largest first; rows that are held back come after the ones that can be cleaned.
    static func ordered(_ rows: [SystemJunkItem]) -> [SystemJunkItem] {
        rows.sorted { a, b in
            if a.isCleanable != b.isCleanable { return a.isCleanable }
            if a.isFolded != b.isFolded { return !a.isFolded }
            if a.bytes != b.bytes { return a.bytes > b.bytes }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    /// Folds the rows below the rule's size into one "N smaller logs" row, and the small
    /// ones that are held back into another, so the list stays readable.
    private func fold(
        _ rows: [SystemJunkItem], kind: SystemJunkKindID, folder: String, noun: String, things: String
    ) -> [SystemJunkItem] {
        let limit = SystemJunkRules.foldBelowBytes
        var kept = rows.filter { $0.bytes >= limit || $0.isNotJunk }
        for held in [false, true] {
            let small = rows.filter { $0.bytes < limit && !$0.isNotJunk && $0.isCleanable != held }
            guard small.count > 1 else {
                kept += small
                continue
            }
            let id = "junk.\(kind.rawValue):smaller" + (held ? "-held" : "")
            let count = ByteFormat.count(small.count)
            let title = held ? "\(count) smaller \(noun) in use" : "\(count) smaller \(noun)"
            kept.append(SystemJunkItem(
                id: id, kind: kind, title: title, evidence: folder,
                what: "\(count) small \(things)", places: [env.expand(folder)], parts: Self.merged(small.flatMap(\.parts), id: id, title: title),
                entries: small.count, isFolded: true, blocked: held ? "In use right now" : nil))
        }
        return Self.ordered(kept)
    }

    /// Parts that are removed the same way and wait for the same apps, joined into one.
    static func merged(_ parts: [CleanItem], id: String, title: String) -> [CleanItem] {
        struct Key: Hashable {
            var method: CleanMethod
            var apps: [String]
        }
        var order: [Key] = []
        var groups: [Key: CleanItem] = [:]
        for part in parts {
            let key = Key(method: part.method, apps: part.requiresClosedApps.sorted())
            if var group = groups[key] {
                group.paths += part.paths
                group.bytes += part.bytes
                group.files += part.files
                if let m = part.modified { group.modified = max(group.modified ?? m, m) }
                if let o = part.oldest { group.oldest = min(group.oldest ?? o, o) }
                group.selected = group.selected && part.selected
                group.blocked = group.blocked ?? part.blocked
                groups[key] = group
            } else {
                var group = part
                group.id = "\(id)#\(order.count + 1)"
                group.title = title
                order.append(key)
                groups[key] = group
            }
        }
        return order.compactMap { groups[$0] }
    }

    // MARK: - The report

    /// Puts the kinds together with what is left alone: the Trash and its size, places that
    /// could not be read, and, when the root helper is installed, the system's own logs and
    /// caches.
    public func report(kinds: [SystemJunkKind], survey: SystemJunkSurvey) async -> SystemJunkReport {
        var kinds = kinds
        if let system = await systemRow(survey.exclusions) {
            if let i = kinds.firstIndex(where: { $0.id == .logs }) {
                kinds[i].items = Self.ordered(kinds[i].items + [system])
            } else {
                kinds.append(SystemJunkKind(id: .logs, items: [system]))
            }
        }
        let trash = env.expand("~/.Trash")
        let trashBytes: Int64? = FSScan.isReadable(trash) ? FSScan.measure(trash).bytes : nil
        return SystemJunkReport(
            kinds: kinds, leftAlone: SystemJunkRules.leftAlone, trashBytes: trashBytes,
            unreadable: unreadablePlaces(survey))
    }

    /// The places this section wanted to look at and could not open. They are left out and
    /// named, so the user knows the figure is not the whole picture.
    func unreadablePlaces(_ survey: SystemJunkSurvey) -> [SystemJunkUnreadable] {
        var out: [SystemJunkUnreadable] = []
        func note(_ kind: SystemJunkKindID, _ name: String) {
            let place = SystemJunkUnreadable(kind: kind, name: name)
            if !out.contains(place) { out.append(place) }
        }
        func check(_ url: URL, _ kind: SystemJunkKindID, _ name: String) {
            if Self.isSealed(url) { note(kind, name) }
        }
        check(env.expand("~/Library/Logs"), .logs, "Logs")
        check(env.expand("~/Library/Caches"), .appCaches, "App caches")
        for rule in SystemJunkRules.browsers {
            for folder in folders(of: rule) { check(folder, .browserCaches, "\(rule.title) cache") }
        }
        if let thumbnails = thumbnailCache(survey), !FSScan.isReadable(thumbnails), !survey.exclusions.covers(thumbnails) {
            note(.thumbnailCaches, "Quick Look thumbnails")
        }
        return out
    }

    /// Whether a folder, or a folder on the way to it, is there and may not be opened.
    static func isSealed(_ url: URL) -> Bool {
        if let dir = opendir(url.path) {
            closedir(dir)
            return false
        }
        return errno == EPERM || errno == EACCES
    }

    /// Whether the user excluded something in the folders the root helper clears. The helper
    /// keeps its own list and cannot be told of exclusions, so it is not asked at all then.
    private func helperWouldMeet(_ exclusions: SystemJunkClaims) -> Bool {
        ["/Library/Logs", "/Library/Caches", "/private/var/log", "/var/log"].map { env.expand($0) }
            .contains { exclusions.covers($0) || exclusions.reachInto($0) }
    }

    /// The system's own logs and caches, measured by the root helper. Nil when the helper
    /// is not installed, does not answer or finds nothing: the row is simply left out.
    private func systemRow(_ exclusions: SystemJunkClaims) async -> SystemJunkItem? {
        guard !helperWouldMeet(exclusions), await context.helper.status() == .installed,
              let reply = try? await context.helper.run(.measureSystemJunk), reply.ok, reply.bytes > 0
        else { return nil }
        return SystemJunkItem(
            id: Self.systemRowID, kind: .logs, title: "System logs and caches",
            evidence: SystemJunkRules.systemEvidence, what: "Folders only the helper tool can reach",
            places: [env.expand("/Library/Logs")], source: .helper, bytes: reply.bytes, why: SystemJunkRules.systemWhy, whatHappens: SystemJunkRules.systemWhat)
    }

    public static let systemRowID = "junk.system"

    // MARK: - Before a clean

    /// The requests that clean `rows`, checked against the Mac as it is now rather than as
    /// it was when scanned: an app that was opened since holds its folders back, and what
    /// changed a moment ago, became a link, got a repository in it or is used by a running
    /// program is left alone. `held` says what was left and why.
    ///
    /// Rows the root helper cleans are not in here; see `cleanSystemFolders`.
    public func cleanRequests(for rows: [SystemJunkItem]) async -> (requests: [CleanRequest], held: [CleanOutcome]) {
        guard !context.isDemo else { return ([], []) }
        let apps = SystemJunkApps.installed(env)
        let running = env.runningBundleIDs()
        let appFolders = ["~/Library/Caches", "~/Library/Logs"].map { env.expand($0).standardizedFileURL.path }
        let exclusions = SystemJunkClaims(context.settings.value.exclusions.map { env.expand($0) })
        let now = env.now()
        var requests: [CleanRequest] = []
        var held: [CleanOutcome] = []

        for row in rows where row.source != .helper {
            func hold(_ reason: String, _ title: String? = nil) {
                held.append(CleanOutcome(id: row.id, section: .systemJunk, title: title ?? row.title, skipped: reason))
            }
            if let reason = row.blocked ?? missingTool(row) {
                hold(reason)
                continue
            }
            // A folded row's places are the folder its things are in; those are looked at below.
            if row.source == .files, !row.isFolded,
               let reason = row.places.lazy.compactMap({ Self.reasonToKeep($0, kind: row.kind) }).first {
                hold(reason)
                continue
            }
            // The engine checks exclusions for what it removes itself, not for what a tool does.
            if row.source == .command {
                if row.paths.contains(where: { exclusions.covers($0) || exclusions.reachInto($0) }) {
                    hold("Excluded in Settings")
                } else {
                    requests += row.requests()
                }
                continue
            }
            for request in row.requests() {
                // The engine skips a request whose app is open. Add the apps that own each
                // folder by name, in case one was opened after the scan, and keep folders of
                // different apps in requests of their own, so one app holds back only its own.
                var order: [[String]] = []
                var groups: [[String]: [URL]] = [:]
                for path in request.paths {
                    var owners = request.requiresClosedApps
                    if let name = appFolders.lazy.compactMap({ Self.folderName(of: path, below: $0) }).first {
                        let found = name.hasSuffix(SystemJunkRules.electronUpdaterSuffix)
                            ? apps.owners(ofUpdaterFolder: name, running: running)
                            : apps.owners(ofCacheFolder: Self.withoutUpdaterSuffix(name), running: running)
                        for id in found where !owners.contains(id) { owners.append(id) }
                    }
                    if let reason = reasonToHold(path, kind: row.kind, tied: apps.hasInstalled(owners), now: now) {
                        hold(reason, row.isFolded ? path.lastPathComponent : nil)
                        continue
                    }
                    if groups[owners] == nil { order.append(owners) }
                    groups[owners, default: []].append(path)
                }
                for (index, owners) in order.enumerated() {
                    var part = request
                    if order.count > 1 { part.id = "\(request.id)#\(index + 1)" }
                    part.paths = groups[owners] ?? []
                    part.requiresClosedApps = owners
                    requests.append(part)
                }
            }
        }
        guard !requests.isEmpty else { return ([], held) }
        // A server or a tool in Terminal is not an app. Its command line says what it uses.
        let checked = InUse.check(requests, running: await runningCommands(), env: env)
        return (checked.free, held + checked.held)
    }

    /// Why one place is left alone after all, looking at it just before it is cleaned. `tied`:
    /// it belongs to an installed app, so the engine can see whether that is open.
    private func reasonToHold(_ path: URL, kind: SystemJunkKindID, tied: Bool, now: Date) -> String? {
        if !isWhereItSays(path) { return "It leads through a link to somewhere else" }
        if let reason = Self.reasonToKeep(path, kind: kind) { return reason }
        if kind == .updaterLeftovers, Self.isFresh(Self.lastChange(in: path), now: now) { return Self.updatingReason }
        if kind == .appCaches, !tied, Self.isFresh(FSScan.measure(path).newest, now: now) { return Self.inUseReason }
        return nil
    }

    /// The name of the folder or file directly below `parent` that `path` is or is in.
    static func folderName(of path: URL, below parent: String) -> String? {
        let p = path.standardizedFileURL.path
        guard p.hasPrefix(parent + "/") else { return nil }
        return p.dropFirst(parent.count + 1).split(separator: "/").first.map(String.init)
    }

    /// "com.example.app.ShipIt" → "com.example.app".
    static func withoutUpdaterSuffix(_ name: String) -> String {
        name.hasSuffix(SystemJunkRules.squirrelSuffix) ? String(name.dropLast(SystemJunkRules.squirrelSuffix.count)) : name
    }

    /// Has the root helper clear the system's logs and caches. With `dryRun` nothing is
    /// changed and the outcome carries the size that was measured.
    public func cleanSystemFolders(_ row: SystemJunkItem, dryRun: Bool) async -> CleanOutcome {
        var outcome = CleanOutcome(id: row.id, section: .systemJunk, title: row.title)
        guard !context.isDemo, row.source == .helper else { return outcome }
        if dryRun {
            outcome.freedBytes = row.bytes
            outcome.removedItems = max(row.entries, 1)
            return outcome
        }
        guard !helperWouldMeet(SystemJunkClaims(context.settings.value.exclusions.map { env.expand($0) })) else {
            outcome.skipped = "Excluded in Settings"
            return outcome
        }
        do {
            let reply = try await context.helper.run(.cleanSystemJunk)
            // What was cleared counts even when the helper could not clear all of it.
            if reply.ok || reply.bytes > 0 {
                outcome.freedBytes = reply.bytes
                outcome.removedItems = max(row.entries, 1)
                await context.log.record(ActivityEntry(
                    kind: .clean, title: "Clean system logs and caches",
                    result: "\(ByteFormat.string(reply.bytes)) cleared", bytes: reply.bytes, items: outcome.removedItems,
                    details: [ActivityDetail(path: SystemJunkRules.systemEvidence, bytes: reply.bytes)]))
            }
            if !reply.ok {
                outcome.failures.append(reply.output.isEmpty ? "The helper tool could not clear the system folders" : reply.output)
            }
        } catch {
            outcome.skipped = "\(error)"
        }
        return outcome
    }
}
