import Foundation

/// Looks for what developer tools leave behind, in five areas: package caches, containers,
/// Xcode, build folders and AI tools. It only reads: folders are measured and tools are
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
        guard !context.isDemo else { return .demo() }
        let settings = context.settings.value
        let running = await runningCommands()

        async let packages = PackageCacheScanner(context: context).scan(progress: progress)
        async let containers = ContainerScanner(context: context).scan(progress: progress)
        async let xcode = XcodeScanner(context: context).scan(progress: progress)
        async let builds = BuildFolderScanner(context: context).scan(progress: progress)
        async let ai = AIToolScanner(context: context, running: running).scan(progress: progress)

        let (p, c, x, b, a) = await (packages, containers, xcode, builds, ai)
        var notes = x.notes + b.notes
        if running == nil {
            notes.append("The running programs could not be listed, so caches a running agent may be using are not offered.")
        }
        var report = DeveloperReport(
            groups: [
                DeveloperGroup(id: .packageCaches, rows: p),
                c,
                DeveloperGroup(id: .xcode, rows: x.rows),
                DeveloperGroup(id: .buildFolders, rows: b.rows),
                DeveloperGroup(id: .aiTools, rows: a),
            ],
            scope: settings.developerScope, staleBuildFolderDays: settings.staleBuildFolderDays,
            staleSimulatorDays: settings.staleSimulatorDays, notes: notes)
        // When the running programs are not known, a daemon has to be assumed.
        if running.map(RunningCommands.hasGradleDaemon) ?? true { report.partsInUse = [DeveloperCleaner.gradlePartID] }
        return report
    }
}
