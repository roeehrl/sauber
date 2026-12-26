import Foundation

/// Reads what the Maintenance screen shows: the helper's state, the local snapshots, when
/// each task last ran and the newest lines of the activity log. Changes nothing.
public struct MaintenanceScanner: Sendable {
    public let context: AppContext
    /// The user whose home folder "Reset home folder permissions" is about.
    public var userID: UInt32

    public init(context: AppContext) {
        self.context = context
        self.userID = getuid()
    }

    /// Reads the disk and reports. Changes nothing.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> MaintenanceReport {
        if context.isDemo { return .demo() }
        let env = context.env
        let settings = context.settings.value
        let now = env.now()

        progress(L("Helper tool"))
        let helper = await context.helper.status()

        progress(L("Local Time Machine snapshots"))
        let snapshots = await readSnapshots(helper: helper)

        progress(L("Activity log"))
        let entries = await context.log.entries(limit: 200)
        let history = MaintenanceHistory.load(context).merged(with: entries)
        let volumeName = VolumeInfo.name(of: env.home)

        var report = MaintenanceReport(
            tasks: MaintenanceTaskID.allCases.map {
                MaintenanceText.task(
                    $0, snapshots: snapshots, lastRun: history[$0], volumeName: volumeName, units: settings.units,
                    now: now, userID: userID)
            },
            snapshots: snapshots,
            activity: Self.activity(from: entries),
            logRetentionDays: settings.logRetentionDays,
            helper: helper,
            // With the scan switched off, any launch agent of Sauber's is one too many, also
            // one that an earlier version wrote.
            scheduleInstalled: settings.weeklyScan ? schedule.isInstalled : schedule.hasAgent,
            volumeName: volumeName,
            units: settings.units)
        report.summarise()
        return report
    }

    /// The weekly scan's launch agent, in this context's home folder. launchd is asked only
    /// on the real system.
    public var schedule: ScheduleInstaller {
        ScheduleInstaller(
            env: context.env, appBundle: SauberBundle.url, userID: userID,
            launchctl: context.env.isRealRoot ? URL(fileURLWithPath: "/bin/launchctl") : nil)
    }

    /// The newest log entries as lines of "Recent activity". The clean engine's own record
    /// of the Quick Look reset is left out: the task's maintenance entry stands for it.
    public static func activity(from entries: [ActivityEntry]) -> [MaintenanceActivity] {
        entries
            .filter { !($0.kind == .clean && $0.title == MaintenanceReport.quickLookEngineTitle) }
            .sorted { $0.date > $1.date }
            .prefix(MaintenanceReport.activityLimit)
            .map { MaintenanceActivity(id: $0.id, date: $0.date, what: $0.title, result: $0.result) }
    }

    // MARK: - Snapshots

    /// Asks the helper for the snapshots. Without the helper, listing them needs no root,
    /// so Sauber asks `tmutil` itself. Nil when neither can say.
    func readSnapshots(helper: HelperStatus) async -> LocalSnapshots? {
        if helper == .installed, let reply = try? await context.helper.run(.listLocalSnapshots), reply.ok {
            var snapshots = LocalSnapshots(reply: reply)
            // The helper runs as root, where macOS may not report what it can clear on
            // demand. The same figure read as the user fills the gap.
            if snapshots.count > 0, snapshots.bytes == 0 { snapshots.bytes = clearableOnDemand() }
            return snapshots
        }
        let env = context.env
        let tmutil = env.expand("/usr/bin/tmutil")
        guard FileManager.default.isExecutableFile(atPath: tmutil.path),
              let output = try? await ProcessRunner.run(tmutil, ["listlocalsnapshots", "/"], timeout: 30), output.ok
        else { return nil }
        let names = LocalSnapshots.parse(output.text)
        return LocalSnapshots(names: names, bytes: names.isEmpty ? 0 : clearableOnDemand())
    }

    /// The space macOS says it can clear on demand on the startup disk. Zero in tests,
    /// which have no disk of their own.
    private func clearableOnDemand() -> Int64 {
        context.env.isRealRoot ? LocalSnapshots.volumeSpace(context.env.home).purgeable : 0
    }
}
