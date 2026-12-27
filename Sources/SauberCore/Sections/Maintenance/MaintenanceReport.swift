import Foundation

/// The six maintenance tasks, in the order the screen lists them.
public enum MaintenanceTaskID: String, Codable, Sendable, CaseIterable, Identifiable {
    case thinSnapshots
    case flushDNS
    case reindexSpotlight
    case resetPermissions
    case verifyDisk
    case resetQuickLook

    public var id: String { rawValue }

    /// The name on the row, and the title of the task's entries in the activity log.
    public var title: String {
        switch self {
        case .thinSnapshots: L("Thin local snapshots")
        case .flushDNS: L("Flush DNS cache")
        case .reindexSpotlight: L("Reindex Spotlight")
        case .resetPermissions: L("Reset home folder permissions")
        case .verifyDisk: L("Verify startup disk")
        case .resetQuickLook: L("Reset Quick Look cache")
        }
    }

    /// Whether the task changes system settings and so runs through the root helper.
    public var needsHelper: Bool { self != .resetQuickLook }

    /// The helper's job for this task. Nil for the one task that needs no root.
    public func helperTask(userID: UInt32) -> HelperTask? {
        switch self {
        case .thinSnapshots: .thinLocalSnapshots
        case .flushDNS: .flushDNSCache
        case .reindexSpotlight: .reindexSpotlight
        case .resetPermissions: .resetHomePermissions(uid: userID)
        case .verifyDisk: .verifyStartupDisk
        case .resetQuickLook: nil
        }
    }

    /// The exact commands the task runs, as the user would type them.
    public func commands(userID: UInt32) -> [String] {
        helperTask(userID: userID)?.commandLines ?? ["qlmanage -r cache", "qlmanage -r"]
    }

    /// A question to ask before running, for the tasks that take a while or change a lot.
    /// Nil for the ones that are over in a moment.
    public var confirmation: String? {
        switch self {
        case .reindexSpotlight:
            L("Rebuild the Spotlight index? Search misses files until it is done, which can take hours.")
        case .resetPermissions:
            L("Reset the permissions of your home folder? macOS puts ownership and access of what is in it back to the defaults.")
        case .verifyDisk:
            L("Verify the startup disk now? The Mac can pause for a moment while the check runs.")
        case .thinSnapshots, .flushDNS, .resetQuickLook:
            nil
        }
    }
}

/// The last time a task ran and how it ended.
public struct MaintenanceRun: Sendable, Codable, Equatable {
    public var date: Date
    /// "No errors", "21.5 GB returned", "Failed: …"
    public var result: String
    public var ok: Bool

    public init(date: Date, result: String, ok: Bool) {
        self.date = date
        self.result = result
        self.ok = ok
    }
}

/// One row of the task list.
public struct MaintenanceTask: Sendable, Codable, Identifiable, Equatable {
    public var id: MaintenanceTaskID
    public var title: String
    /// What the task is for.
    public var text: String
    /// The quiet note beside the button: "Never run", "Last run 4 months ago",
    /// "Frees up to 21.5 GB".
    public var meta: String
    /// Marked with a lock: runs through the helper.
    public var needsHelper: Bool
    /// The task has something to give back right now, so it is drawn in the accent colour.
    public var highlighted: Bool
    /// The commands it runs, one per line.
    public var command: String
    public var lastRun: MaintenanceRun?

    public init(
        id: MaintenanceTaskID, title: String, text: String, meta: String, needsHelper: Bool, highlighted: Bool,
        command: String, lastRun: MaintenanceRun? = nil
    ) {
        self.id = id
        self.title = title
        self.text = text
        self.meta = meta
        self.needsHelper = needsHelper
        self.highlighted = highlighted
        self.command = command
        self.lastRun = lastRun
    }
}

/// One line of "Recent activity".
public struct MaintenanceActivity: Sendable, Codable, Identifiable, Equatable {
    public var id: UUID
    public var date: Date
    /// The date as it is shown. Set only by the sample data; otherwise the screen writes
    /// `date` out itself.
    public var when: String?
    /// "Scan", "Clean", "Verify startup disk"
    public var what: String
    /// "183.3 GB safe to clear", "No errors"
    public var result: String

    public init(id: UUID = UUID(), date: Date, when: String? = nil, what: String, result: String) {
        self.id = id
        self.date = date
        self.when = when
        self.what = what
        self.result = result
    }
}

/// What a scan of this section found.
public struct MaintenanceReport: SectionReport {
    public static let section = SectionID.maintenance
    public var totals: SectionTotals
    public var headline: String
    public var attention: Attention?

    public var tasks: [MaintenanceTask]
    /// Local Time Machine snapshots, or nil when they could not be listed.
    public var snapshots: LocalSnapshots?
    /// The newest entries of the activity log, newest first.
    public var activity: [MaintenanceActivity]
    public var logRetentionDays: Int
    public var helper: HelperStatus
    /// Whether the weekly scan's launch agent is really in place.
    public var scheduleInstalled: Bool
    /// The startup disk's name, for the sentence about verifying it.
    public var volumeName: String
    public var units: ByteUnits

    public init(
        totals: SectionTotals = .zero, headline: String = "", attention: Attention? = nil,
        tasks: [MaintenanceTask] = [], snapshots: LocalSnapshots? = nil, activity: [MaintenanceActivity] = [],
        logRetentionDays: Int = 30, helper: HelperStatus = .unavailable, scheduleInstalled: Bool = false,
        volumeName: String = "Macintosh HD", units: ByteUnits = .decimal
    ) {
        self.totals = totals
        self.headline = headline
        self.attention = attention
        self.tasks = tasks
        self.snapshots = snapshots
        self.activity = activity
        self.logRetentionDays = logRetentionDays
        self.helper = helper
        self.scheduleInstalled = scheduleInstalled
        self.volumeName = volumeName
        self.units = units
    }

    /// The sentence beside "6 tasks".
    public static let summaryText = L("that macOS will not run for you. None is needed often; each says when it helps.")
    /// The note at the foot of the screen.
    public static let footnote = L("Sauber leaves out tasks that no longer do anything on current macOS, such as periodic scripts and cache rebuilds.")
    /// How many log entries a report carries for "Recent activity".
    public static let activityLimit = 12
    /// The title the clean engine gives its own record of the Quick Look reset. The task
    /// also writes a maintenance entry, which is the one "Recent activity" shows.
    public static let quickLookEngineTitle = L("Quick Look cache")
    /// What marks that record, whatever language its title is in.
    public static let quickLookEngineTask = "maintenance.quicklook.engine"

    /// Whether a log entry is the clean engine's record of the Quick Look reset. An entry
    /// from before entries were marked is known by its title.
    public static func isQuickLookEngineEntry(_ entry: ActivityEntry) -> Bool {
        guard entry.kind == .clean else { return false }
        return entry.task.map { $0 == quickLookEngineTask } ?? (entry.title == quickLookEngineTitle)
    }

    /// "6 tasks"
    public var figure: String {
        L("\(tasks.count) tasks")
    }

    public func task(_ id: MaintenanceTaskID) -> MaintenanceTask? {
        tasks.first { $0.id == id }
    }

    /// Fills in the three things every report says about itself from its tasks.
    public mutating func summarise() {
        totals = SectionTotals(foundBytes: 0, safeBytes: 0, reviewBytes: 0, items: tasks.count)
        headline = figure
        attention = nil
    }

    /// Changes the report to show that a task has just run, without looking at the disk
    /// again: the row's note, the snapshots if they were thinned, and a line of activity.
    public mutating func note(_ outcome: MaintenanceOutcome, for id: MaintenanceTaskID, at now: Date, userID: UInt32 = 0) {
        let run = MaintenanceRun(date: now, result: outcome.result, ok: outcome.ok)
        if id == .thinSnapshots, outcome.ok {
            snapshots = LocalSnapshots(names: [], bytes: 0, isEstimate: snapshots?.isEstimate ?? true)
        }
        if let index = tasks.firstIndex(where: { $0.id == id }) {
            tasks[index] = MaintenanceText.task(
                id, snapshots: snapshots, lastRun: run, volumeName: volumeName, units: units, now: now, userID: userID)
        }
        activity.insert(MaintenanceActivity(date: now, what: id.title, result: outcome.result), at: 0)
        activity = Array(activity.prefix(Self.activityLimit))
    }

    /// The sample data. `safeBytes` is what the last scan found safe to clear.
    public static func demo(safeBytes: Int64 = SystemJunkReport.demo().totals.safeBytes) -> MaintenanceReport {
        let now = Date()
        let day: TimeInterval = 86_400
        let snapshots = LocalSnapshots(
            names: [
                "com.apple.TimeMachine.2026-12-25-061502.local",
                "com.apple.TimeMachine.2026-12-25-071448.local",
                "com.apple.TimeMachine.2026-12-25-081511.local",
            ],
            bytes: 6_200_000_000, isEstimate: false)
        let runs: [MaintenanceTaskID: MaintenanceRun] = [
            .reindexSpotlight: MaintenanceRun(date: now.addingTimeInterval(-125 * day), result: L("Rebuilding started"), ok: true),
            .verifyDisk: MaintenanceRun(date: now.addingTimeInterval(-62 * day), result: L("No errors"), ok: true),
        ]
        let today = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: now) ?? now
        var report = MaintenanceReport(
            tasks: MaintenanceTaskID.allCases.map {
                MaintenanceText.task(
                    $0, snapshots: snapshots, lastRun: runs[$0], volumeName: "Macintosh HD", units: .decimal,
                    now: now, userID: 501)
            },
            snapshots: snapshots,
            activity: [
                MaintenanceActivity(date: today, when: L("Today, 09:41"), what: L("Scan"), result: L("\(ByteFormat.string(safeBytes)) safe to clear")),
                MaintenanceActivity(
                    date: now.addingTimeInterval(-7 * day), when: L("18 Dec"), what: L("Clean"), result: L("12.3 GB cleared, 388 items")),
                MaintenanceActivity(
                    date: now.addingTimeInterval(-62 * day), when: L("24 Oct"), what: MaintenanceTaskID.verifyDisk.title, result: L("No errors")),
            ],
            logRetentionDays: 30, helper: .installed, scheduleInstalled: false, volumeName: "Macintosh HD", units: .decimal)
        report.summarise()
        return report
    }
}

/// The words of the task list, in one place so the scanner and the sample data agree.
public enum MaintenanceText {
    /// One row, from what is known about it.
    public static func task(
        _ id: MaintenanceTaskID, snapshots: LocalSnapshots?, lastRun: MaintenanceRun?, volumeName: String,
        units: ByteUnits, now: Date, userID: UInt32
    ) -> MaintenanceTask {
        var meta = Self.meta(id, lastRun: lastRun, now: now)
        var highlighted = false
        if id == .thinSnapshots, let snapshots, snapshots.count > 0 {
            highlighted = true
            meta = snapshots.bytes > 0
                ? L("Frees up to \(ByteFormat.string(snapshots.bytes, units: units))")
                : L("\(snapshots.count) snapshots")
        }
        return MaintenanceTask(
            id: id, title: id.title, text: text(id, snapshots: snapshots, volumeName: volumeName, units: units),
            meta: meta, needsHelper: id.needsHelper, highlighted: highlighted,
            command: id.commands(userID: userID).joined(separator: "\n"), lastRun: lastRun)
    }

    /// What a task is for.
    public static func text(_ id: MaintenanceTaskID, snapshots: LocalSnapshots?, volumeName: String, units: ByteUnits) -> String {
        switch id {
        case .thinSnapshots:
            guard let snapshots else {
                return L("Local Time Machine snapshots hold space until macOS drops them, within a day. This returns the space now.")
            }
            guard snapshots.count > 0 else {
                return L("No local Time Machine snapshots right now. macOS drops them within a day of making them.")
            }
            guard snapshots.bytes > 0 else {
                return L("\(snapshots.count) Time Machine snapshots hold space. macOS drops them within a day; this returns the space now.")
            }
            let size = ByteFormat.string(snapshots.bytes, units: units)
            return snapshots.isEstimate
                ? L("\(snapshots.count) Time Machine snapshots hold up to \(size). macOS drops them within a day; this returns the space now.")
                : L("\(snapshots.count) Time Machine snapshots hold \(size). macOS drops them within a day; this returns the space now.")
        case .flushDNS:
            return L("For when a site that works everywhere else will not load here.")
        case .reindexSpotlight:
            return L("For when search misses files you know exist. Rebuilding runs in the background and can take hours.")
        case .resetPermissions:
            return L("For when apps cannot save into folders you own.")
        case .verifyDisk:
            return L("A read-only First Aid check of \(volumeName). The Mac pauses briefly while it runs.")
        case .resetQuickLook:
            return L("For when previews or thumbnails are blank or out of date.")
        }
    }

    /// "Never run", "Last run 4 months ago", "No errors, 2 months ago", "Failed 3 days ago".
    public static func meta(_ id: MaintenanceTaskID, lastRun: MaintenanceRun?, now: Date) -> String {
        guard let lastRun else { return L("Never run") }
        let when = ago(lastRun.date, now: now)
        if !lastRun.ok { return L("Failed \(when)") }
        if id == .verifyDisk { return "\(lastRun.result), \(when)" }
        return L("Last run \(when)")
    }

    /// "just now", "3 hours ago", "2 months ago"
    public static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(now.timeIntervalSince(date), 0)
        if seconds < 60 { return L("just now") }
        if seconds < 3600 { return L("\(Int(seconds / 60)) minutes ago") }
        if seconds < 86_400 { return L("\(Int(seconds / 3600)) hours ago") }
        if seconds < 86_400 * 60 { return L("\(Int(seconds / 86_400)) days ago") }
        if seconds < 86_400 * 365 { return L("\(Int(seconds / (86_400 * 30))) months ago") }
        return L("\(Int(seconds / (86_400 * 365))) years ago")
    }

    /// The result of a run that did not work, with what went wrong if that is known.
    public static func failed(_ why: String = "") -> String {
        why.isEmpty ? L("Failed") : L("Failed: \(why)")
    }

    /// Whether a log entry is of a run that did not work. An entry says so itself. One
    /// from before entries said so is read by its words, which were English.
    public static func isFailure(_ entry: ActivityEntry) -> Bool {
        entry.ok.map { !$0 } ?? entry.result.hasPrefix("Failed")
    }
}
