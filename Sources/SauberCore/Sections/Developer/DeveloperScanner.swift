import Foundation

/// Looks for what developer tools leave behind: package caches, containers, virtual
/// machines, Xcode, Android emulators, build folders, worktrees and AI tools. It only reads: folders are measured and tools are
/// asked questions, nothing is changed.
public struct DeveloperScanner: Sendable {
    public let context: AppContext
    /// Lists the command lines of running programs, or nil when it cannot. Tests replace it.
    let runningCommands: @Sendable () async -> [String]?

    public init(context: AppContext) {
        self.init(context: context, runningCommands: { await RunningCommands.list(context.env) })
    }

    init(context: AppContext, runningCommands: @escaping @Sendable () async -> [String]?) {
        self.context = context
        self.runningCommands = runningCommands
    }

    /// Reads the disk and reports. Changes nothing. `progress` is told what is being
    /// looked at, as a path or a command.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DeveloperReport {
        guard !context.isDemo else { return context.env.isDeveloperDemo ? .demo() : DeveloperReport(groups: [], scope: .staleOnly) }
        let settings = context.settings.value
        let running = await runningCommands()

        async let packages = PackageCacheScanner(context: context).scan(progress: progress)
        async let containers = ContainerScanner(context: context).scan(progress: progress)
        async let xcode = XcodeScanner(context: context).scan(progress: progress)
        async let builds = BuildFolderScanner(context: context, running: running).scan(progress: progress)
        async let ai = AIToolScanner(context: context, running: running).scan(progress: progress)
        async let trees = WorktreeScanner(context: context, running: running).scan(progress: progress)
        async let machines = VirtualMachineScanner(context: context, running: running).scan(progress: progress)
        async let emulators = EmulatorScanner(context: context, running: running).scan(progress: progress)
        async let disks = ContainerScanner(context: context).orphanDiskRow(running: running, progress: progress)

        var (p, c, x, b, a) = await (packages, containers, xcode, builds, ai)
        if let row = await disks { c.rows.append(row) }
        var notes = x.notes + b.notes
        if running == nil {
            notes.append(L("The running programs could not be listed, so nothing that one of them may be using is selected."))
        }
        var report = DeveloperReport(
            groups: [
                DeveloperGroup(id: .packageCaches, rows: Self.markingInUse(p, running)),
                c,
                await machines,
                DeveloperGroup(id: .xcode, rows: Self.markingInUse(x.rows, running)),
                await emulators,
                DeveloperGroup(id: .buildFolders, rows: b.rows),
                await trees,
                DeveloperGroup(id: .aiTools, rows: a),
            ],
            scope: settings.developerScope, staleBuildFolderDays: settings.staleBuildFolderDays,
            staleSimulatorDays: settings.staleSimulatorDays, notes: notes)
        // When the running programs are not known, a daemon has to be assumed.
        if running.map(RunningCommands.hasGradleDaemon) ?? true { report.partsInUse = [DeveloperCleaner.gradlePartID] }
        return report
    }

    /// Package caches and DerivedData that a running program uses are shown, but cannot be
    /// selected: a browser of Playwright's that is open, a build in Terminal.
    private static func markingInUse(_ rows: [DeveloperRow], _ running: [String]?) -> [DeveloperRow] {
        rows.map { row in
            guard row.blocked == nil, row.id.hasPrefix("packages.") || row.id == DeveloperCleaner.derivedDataPartID,
                  row.parts.contains(where: { DeveloperCleaner.inUse($0, running: running) != nil })
            else { return row }
            var row = row
            row.blocked = L("In use")
            return row
        }
    }
}
