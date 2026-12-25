import Foundation

/// Where a rule's data lives.
public enum RuleTarget: Sendable, Hashable {
    /// One file or folder: "~/.gradle/caches".
    case path(String)
    /// Every child of a folder becomes its own row: "~/Library/Logs".
    case children(String)
}

/// One thing Sauber knows how to clean, written down as data: where it is, how it is
/// removed, whether it is selected for the user, and the words that explain it.
///
/// Rules are compiled into the app, so they change only with a verified update.
public struct Rule: Sendable, Identifiable {
    public var id: String
    public var section: SectionID
    /// The group a row is listed under within its section ("logs", "packageCaches").
    public var group: String
    public var title: String
    public var subtitle: String
    public var targets: [RuleTarget]
    public var method: CleanMethod
    public var state: SafetyState
    /// Selected without the user asking. Only for data that rebuilds itself.
    public var selected: Bool
    /// It holds something that cannot be recreated (a database volume, chat history).
    public var holdsData: Bool
    public var why: String
    public var whatHappens: String
    /// Apps that must be closed, by bundle ID.
    public var requiresClosedApps: [String]
    /// For `.children`: only children not changed for this many days.
    public var minimumAgeDays: Int?
    /// For `.children`: children smaller than this are folded into one "smaller items" row.
    public var foldBelowBytes: Int64

    public init(
        id: String, section: SectionID, group: String, title: String, subtitle: String = "",
        targets: [RuleTarget], method: CleanMethod = .deleteContents, state: SafetyState = .safe,
        selected: Bool = true, holdsData: Bool = false, why: String, whatHappens: String,
        requiresClosedApps: [String] = [], minimumAgeDays: Int? = nil, foldBelowBytes: Int64 = 0
    ) {
        self.id = id
        self.section = section
        self.group = group
        self.title = title
        self.subtitle = subtitle
        self.targets = targets
        self.method = method
        self.state = state
        self.selected = selected
        self.holdsData = holdsData
        self.why = why
        self.whatHappens = whatHappens
        self.requiresClosedApps = requiresClosedApps
        self.minimumAgeDays = minimumAgeDays
        self.foldBelowBytes = foldBelowBytes
    }
}

/// A row in a cleaning list: something found on this Mac that can be removed.
public struct CleanItem: Sendable, Identifiable, Hashable, Codable {
    public var id: String
    public var ruleID: String
    public var group: String
    public var title: String
    public var subtitle: String
    /// What the row shows as proof: the folder, or the exact command Sauber runs.
    public var evidence: String
    public var paths: [URL]
    public var method: CleanMethod
    /// What removing it frees.
    public var bytes: Int64
    /// When the row is the stale part of something bigger, the size of the whole.
    public var totalBytes: Int64?
    public var files: Int
    public var modified: Date?
    public var oldest: Date?
    public var state: SafetyState
    public var selected: Bool
    public var holdsData: Bool
    public var why: String
    public var whatHappens: String
    public var requiresClosedApps: [String]
    /// Why it cannot be cleaned right now ("Xcode is open"), if it cannot.
    public var blocked: String?

    public init(
        id: String, ruleID: String, group: String, title: String, subtitle: String = "", evidence: String,
        paths: [URL], method: CleanMethod, bytes: Int64, totalBytes: Int64? = nil, files: Int = 0,
        modified: Date? = nil, oldest: Date? = nil, state: SafetyState = .safe, selected: Bool = true,
        holdsData: Bool = false, why: String = "", whatHappens: String = "", requiresClosedApps: [String] = [],
        blocked: String? = nil
    ) {
        self.id = id
        self.ruleID = ruleID
        self.group = group
        self.title = title
        self.subtitle = subtitle
        self.evidence = evidence
        self.paths = paths
        self.method = method
        self.bytes = bytes
        self.totalBytes = totalBytes
        self.files = files
        self.modified = modified
        self.oldest = oldest
        self.state = state
        self.selected = selected
        self.holdsData = holdsData
        self.why = why
        self.whatHappens = whatHappens
        self.requiresClosedApps = requiresClosedApps
        self.blocked = blocked
    }

    public func request(section: SectionID) -> CleanRequest {
        CleanRequest(
            id: id, section: section, title: title, paths: paths, method: method,
            requiresClosedApps: requiresClosedApps)
    }
}

/// Turns rules into rows by looking at the disk. Reads only.
public struct RuleEvaluator: Sendable {
    public let env: SystemEnvironment
    /// Paths the user excluded in Settings. Anything at or below one is skipped.
    public let exclusions: [URL]

    public init(env: SystemEnvironment, exclusions: [String] = []) {
        self.env = env
        self.exclusions = exclusions.map { env.expand($0).standardizedFileURL }
    }

    public func isExcluded(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path.lowercased()
        return exclusions.contains { ex in
            let e = ex.path.lowercased()
            return p == e || p.hasPrefix(e + "/")
        }
    }

    /// The rows the rules produce on this Mac, biggest first within each rule. Rules whose
    /// data is missing or empty produce nothing.
    public func evaluate(_ rules: [Rule]) async -> [CleanItem] {
        await withTaskGroup(of: (Int, [CleanItem]).self) { group in
            for (i, rule) in rules.enumerated() {
                group.addTask { (i, self.evaluate(rule)) }
            }
            var parts = [[CleanItem]](repeating: [], count: rules.count)
            for await (i, items) in group { parts[i] = items }
            return parts.flatMap { $0 }
        }
    }

    public func evaluate(_ rule: Rule) -> [CleanItem] {
        let safety = PathSafety(env: env)
        let open = rule.requiresClosedApps.first { env.isRunning($0) }
        let blocked = open.map { "\(Self.shortName($0)) is open" }
        var out: [CleanItem] = []

        for target in rule.targets {
            switch target {
            case .path(let raw):
                let url = env.expand(raw)
                guard FSScan.exists(url), !isExcluded(url) else { continue }
                if !rule.method.isCommand, !safety.isSafe(url, method: rule.method) { continue }
                let m = FSScan.measure(url)
                guard m.bytes > 0 else { continue }
                out.append(item(rule, id: rule.id + ":" + raw, title: rule.title, subtitle: rule.subtitle,
                                paths: [url], measure: m, blocked: blocked))

            case .children(let raw):
                let folder = env.expand(raw)
                guard FSScan.isFolder(folder), !isExcluded(folder) else { continue }
                let cutoff = rule.minimumAgeDays.map { env.now().addingTimeInterval(-Double($0) * 86_400) }
                var rows: [CleanItem] = []
                var small = FSMeasure()
                var smallPaths: [URL] = []
                // A child is removed whole, whatever the rule's method is for the folder.
                let childMethod: CleanMethod = rule.method == .deleteContents ? .delete : rule.method
                for child in FSScan.children(folder) {
                    guard !isExcluded(child) else { continue }
                    if !rule.method.isCommand, !safety.isSafe(child, method: childMethod) { continue }
                    let m = FSScan.measure(child)
                    guard m.bytes > 0 else { continue }
                    if let cutoff, let newest = m.newest, newest > cutoff { continue }
                    if m.bytes < rule.foldBelowBytes {
                        small.add(m)
                        smallPaths.append(child)
                    } else {
                        rows.append(item(rule, id: rule.id + ":" + child.lastPathComponent, title: child.lastPathComponent,
                                         subtitle: rule.subtitle, paths: [child], measure: m, blocked: blocked,
                                         method: childMethod))
                    }
                }
                rows.sort { $0.bytes > $1.bytes }
                if !smallPaths.isEmpty {
                    rows.append(item(rule, id: rule.id + ":smaller", title: "\(ByteFormat.count(smallPaths.count)) smaller items",
                                     subtitle: rule.subtitle, paths: smallPaths, measure: small, blocked: blocked,
                                     method: childMethod, evidence: env.display(folder)))
                }
                out += rows
            }
        }
        return out
    }

    private func item(
        _ rule: Rule, id: String, title: String, subtitle: String, paths: [URL], measure: FSMeasure,
        blocked: String?, method: CleanMethod? = nil, evidence: String? = nil
    ) -> CleanItem {
        let method = method ?? rule.method
        return CleanItem(
            id: id, ruleID: rule.id, group: rule.group, title: title, subtitle: subtitle,
            evidence: evidence ?? method.commandLine ?? (paths.first.map(env.display) ?? ""),
            paths: paths, method: method, bytes: measure.bytes, files: measure.files,
            modified: measure.newest, oldest: measure.oldest, state: rule.state,
            selected: rule.selected && blocked == nil, holdsData: rule.holdsData, why: rule.why,
            whatHappens: rule.whatHappens, requiresClosedApps: rule.requiresClosedApps, blocked: blocked)
    }

    static func shortName(_ bundleID: String) -> String {
        let known = [
            "com.apple.dt.Xcode": "Xcode", "com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome",
            "org.mozilla.firefox": "Firefox", "com.google.android.studio": "Android Studio",
            "com.apple.iphonesimulator": "Simulator", "com.docker.docker": "Docker",
        ]
        return known[bundleID] ?? bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }
}
