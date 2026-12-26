import Observation
import SauberCore
import SwiftUI

/// The state behind the Maintenance screen: the six tasks, the helper tool, the schedule
/// and the newest lines of the activity log.
@Observable
public final class MaintenanceModel: SectionModel {
    public let section = SectionID.maintenance
    public let context: AppContext
    public private(set) var phase: SectionPhase = .idle
    public private(set) var report: MaintenanceReport?

    /// Tasks that are running right now.
    public private(set) var running: Set<MaintenanceTaskID> = []
    public var isWorking: Bool { !running.isEmpty || helperBusy }
    /// Why a task's last run failed or did not start, shown on its row until it runs again.
    public private(set) var problems: [MaintenanceTaskID: String] = [:]
    /// The helper is being installed or removed.
    public private(set) var helperBusy = false
    /// Why installing or removing the helper failed.
    public private(set) var helperProblem: String?
    /// Why the schedule could not be changed.
    public private(set) var scheduleProblem: String?

    /// The first read after a launch restarts a helper that is still the version before an
    /// update. The app turns this off when it does that itself.
    @ObservationIgnored var checksHelperVersion = true
    /// The change to the schedule that is being made, so the next one waits its turn.
    private var scheduling: Task<Void, Never>?

    public init(context: AppContext) {
        self.context = context
    }

    public var totals: SectionTotals { report?.totals ?? .zero }
    public var headline: String { report?.headline ?? "" }
    public var attention: Attention? { report?.attention }
    public var sidebarBadge: String? { nil }

    /// The helper's state as the screen shows it.
    public var helper: HelperStatus { report?.helper ?? .unavailable }

    /// The rows of the task list. Before the first read they are the six tasks with what
    /// each is for, and nothing yet about when it last ran.
    public var tasks: [MaintenanceTask] {
        if let report { return report.tasks }
        return MaintenanceTaskID.allCases.map {
            var task = MaintenanceText.task(
                $0, snapshots: nil, lastRun: nil, volumeName: L("the startup disk"), units: .decimal, now: Date(), userID: 0)
            task.meta = ""
            return task
        }
    }

    /// "6 tasks"
    public var figure: String {
        report?.figure ?? L("\(MaintenanceTaskID.allCases.count) tasks")
    }

    // MARK: - Reading

    public func scan() async {
        if context.isDemo {
            loadDemo()
            return
        }
        phase = .scanning(L("Maintenance tasks"))
        if checksHelperVersion {
            checksHelperVersion = false
            if case .failed(let why) = await HelperRefresh.refreshIfOutdated(context.helper) {
                helperProblem = why
            }
        }
        report = await MaintenanceScanner(context: context).scan { [weak self] what in
            Task { @MainActor in
                guard let self, self.phase.isScanning else { return }
                self.phase = .scanning(what)
            }
        }
        phase = .ready
    }

    public func loadDemo() {
        report = context.env.isDeveloperDemo ? .demo(safeBytes: 193_100_000_000) : .demo()
        running = []
        problems = [:]
        helperProblem = nil
        scheduleProblem = nil
        phase = .ready
    }

    /// Called when the screen comes into view or the app comes to the front: reads again,
    /// so the helper's state follows what the user did in System Settings.
    public func refresh() async {
        guard !context.isDemo, !phase.isScanning, running.isEmpty, !helperBusy else { return }
        await scan()
    }

    // MARK: - Tasks

    /// Whether the row's button starts the task (true) or first has to get the helper.
    public func canRun(_ task: MaintenanceTask) -> Bool {
        !task.needsHelper || helper == .installed
    }

    /// Runs one task and notes how it went. In the demo only the model changes.
    @discardableResult
    public func run(_ id: MaintenanceTaskID) async -> MaintenanceOutcome? {
        guard report != nil, !running.contains(id) else { return nil }
        running.insert(id)
        problems[id] = nil
        let outcome = await MaintenanceRunner(context: context).run(id)
        running.remove(id)

        if context.isDemo {
            report?.note(outcome, for: id, at: Date())
            return outcome
        }
        if !outcome.ok { problems[id] = outcome.result }
        if outcome.started {
            report?.note(outcome, for: id, at: context.env.now(), userID: getuid())
        }
        // Read again for the figures a run changes: the snapshots, the helper, the log.
        if running.isEmpty { await scan() }
        return outcome
    }

    // MARK: - Helper tool

    /// The app could not bring the helper to its own version at start-up.
    func noteHelperProblem(_ why: String) {
        helperProblem = why
    }

    /// Registers the helper with macOS. macOS then asks the user to allow it.
    public func installHelper() async {
        guard !helperBusy else { return }
        helperProblem = nil
        if context.isDemo {
            report?.helper = .installed
            return
        }
        helperBusy = true
        do {
            try await context.helper.install()
        } catch {
            helperProblem = "\(error)"
        }
        helperBusy = false
        await scan()
    }

    public func removeHelper() async {
        guard !helperBusy else { return }
        helperProblem = nil
        if context.isDemo {
            report?.helper = .notInstalled
            return
        }
        helperBusy = true
        do {
            try await context.helper.uninstall()
        } catch {
            helperProblem = "\(error)"
        }
        helperBusy = false
        await scan()
    }

    // MARK: - Schedule

    /// Makes the weekly scan's launch agent match the settings. The settings themselves
    /// are already saved by the time this is called.
    public func applySchedule(_ settings: SauberSettings) async {
        scheduleProblem = nil
        guard !context.isDemo else { return }
        // In the order the switches were moved, so the last one decides.
        let earlier = scheduling
        let work = Task {
            await earlier?.value
            await setSchedule(settings)
        }
        scheduling = work
        await work.value
    }

    private func setSchedule(_ settings: SauberSettings) async {
        // The same work as `ScheduledScan.apply`, in this context's home folder: a model on
        // stand-in data never reaches the real LaunchAgents folder or launchd.
        let installer = MaintenanceScanner(context: context).schedule
        let failure: String? = await withCheckedContinuation { continuation in
            // launchctl is slow enough to keep off the main thread.
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try installer.apply(settings)
                    continuation.resume(returning: nil)
                } catch {
                    continuation.resume(returning: "\(error)")
                }
            }
        }
        scheduleProblem = failure
        report?.scheduleInstalled = failure == nil ? settings.weeklyScan : (report?.scheduleInstalled ?? false)
    }

    /// If the setting and the launch agent disagree (the app was moved, the file was
    /// removed by hand), puts the launch agent right.
    public func reconcileSchedule(_ settings: SauberSettings) async {
        // Settings that could not be read do not say that the user turned the scan off.
        guard !context.isDemo, context.settings.isTrustworthy, let report, report.scheduleInstalled != settings.weeklyScan else { return }
        await applySchedule(settings)
    }
}
