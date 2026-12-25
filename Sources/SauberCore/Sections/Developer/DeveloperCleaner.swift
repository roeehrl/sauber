import Foundation

/// Removes what is selected in the Developer section. Everything goes through the clean
/// engine; this type only decides, right before, what must be left alone after all: a
/// Gradle cache a daemon is still using, DerivedData during an `xcodebuild`, an agent's
/// files a running agent was started from.
public struct DeveloperCleaner: Sendable {
    public let context: AppContext
    /// Lists the command lines of running programs, or nil when it cannot. Tests replace it.
    let runningCommands: @Sendable () async -> [String]?
    /// How long to wait for Gradle daemons to exit after they were told to stop.
    var daemonWait: Duration = .seconds(5)

    public init(context: AppContext) {
        self.init(context: context, runningCommands: { await RunningCommands.list(context.env) })
    }

    init(context: AppContext, runningCommands: @escaping @Sendable () async -> [String]?) {
        self.context = context
        self.runningCommands = runningCommands
    }

    static let gradlePartID = "packages.gradle"
    static let derivedDataPartID = "xcode.derivedData"

    /// Removes the parts of `report` that `selection` covers. With `dryRun` nothing is
    /// changed and the summary says what would be freed.
    public func clean(
        _ report: DeveloperReport, selection: [String: DeveloperSelection], dryRun: Bool = false,
        progress: (@Sendable (CleanProgress) -> Void)? = nil
    ) async -> CleanSummary {
        let parts = report.selectedParts(selection)
        guard !context.isDemo, !parts.isEmpty else { return CleanSummary(dryRun: dryRun) }

        var requests: [CleanRequest] = []
        var skipped: [CleanOutcome] = []
        func skip(_ part: DeveloperPart, _ why: String) {
            skipped.append(CleanOutcome(id: part.id, section: .developer, title: part.title, skipped: why))
        }

        // The running programs are only listed when something selected depends on them.
        let needsRunning = parts.contains {
            $0.id == Self.gradlePartID || $0.id == Self.derivedDataPartID || $0.id.hasPrefix("ai.caches:")
        }
        var running: [String]? = needsRunning && !dryRun ? await runningCommands() : []

        for part in parts {
            if dryRun {
                requests.append(part.request())
            } else if part.id == Self.gradlePartID {
                if let why = await stopGradleDaemons(&running) { skip(part, why) } else { requests.append(part.request()) }
            } else if part.id == Self.derivedDataPartID {
                // Xcode itself is checked by the engine; a build started in Terminal is not an app.
                if let commands = running {
                    if RunningCommands.hasProgram("xcodebuild", in: commands) {
                        skip(part, "xcodebuild is running")
                    } else {
                        requests.append(part.request())
                    }
                } else {
                    skip(part, "Sauber could not check for a running build")
                }
            } else if part.id.hasPrefix("ai.caches:") {
                switch agentRequest(part, running: running) {
                case .success(let request): requests.append(request)
                case .failure(let why): skip(part, why.text)
                }
            } else {
                requests.append(part.request())
            }
        }

        var summary = await context.engine.run(requests, dryRun: dryRun, logTitle: "Clean Developer", progress: progress)
        if dryRun {
            settleDryRun(&summary, parts: parts)
        } else {
            await settleDocker(&summary, parts: parts)
        }
        summary.outcomes += skipped
        summary.freedBytes = summary.outcomes.reduce(0) { $0 + $1.freedBytes }
        summary.removedItems = summary.outcomes.reduce(0) { $0 + $1.removedItems }
        return summary
    }

    // MARK: - Gradle

    /// Makes sure no Gradle daemon is using the cache. Returns why the cache must be left
    /// alone, or nil when it may be emptied.
    private func stopGradleDaemons(_ running: inout [String]?) async -> String? {
        guard let commands = running else { return "Sauber could not check for a running Gradle daemon" }
        guard RunningCommands.hasGradleDaemon(commands) else { return nil }
        guard context.env.tool("gradle") != nil else {
            return "A Gradle daemon is running and gradle is not installed to stop it"
        }
        let stop = CleanRequest(
            id: "packages.gradle.stop", section: .developer, title: "Stop Gradle daemons", paths: [],
            method: .command(tool: "gradle", arguments: ["--stop"]))
        _ = await context.engine.run([stop], logTitle: "Stop Gradle daemons")

        // A daemon takes a moment to exit. One started by another Gradle version does not
        // listen to this one at all, and then the cache stays.
        let deadline = ContinuousClock.now + daemonWait
        while true {
            running = await runningCommands()
            guard let now = running else { return "Sauber could not check for a running Gradle daemon" }
            if !RunningCommands.hasGradleDaemon(now) { return nil }
            if ContinuousClock.now >= deadline { return "A Gradle daemon is still running" }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    // MARK: - Agents

    struct Reason: Error { var text: String }

    /// The request for a part of "Agent caches and logs", checked once more against what is
    /// running now: time has passed since the scan.
    private func agentRequest(_ part: DeveloperPart, running: [String]?) -> Result<CleanRequest, Reason> {
        guard let running else { return .failure(Reason(text: "Sauber could not check which agents are running")) }
        let env = context.env
        let path = String(part.id.dropFirst("ai.caches:".count))
        var request = part.request()

        if let folder = AIToolScanner.cacheFolders.first(where: { $0.path == path }), let program = folder.program {
            if RunningCommands.hasProgram(program, in: running) || RunningCommands.uses(env.expand(folder.path), in: running) {
                return .failure(Reason(text: "\(program) is running"))
            }
        }
        if let folder = AIToolScanner.versionFolders.first(where: { $0.path == path }) {
            // An update since the scan may have moved the command to another version, too.
            let old = Set(AIToolScanner(context: context, running: running).oldVersions(folder).map(\.path))
            request.paths = request.paths.filter { old.contains($0.path) }
            if request.paths.isEmpty { return .failure(Reason(text: "Every old version is in use")) }
        }
        return .success(request)
    }

    // MARK: - Figures

    /// A dry run of the engine counts everything in the folder a command works on. The scan
    /// knows better: `pnpm store prune` leaves what projects use, and Docker's data is in no
    /// folder at all.
    private func settleDryRun(_ summary: inout CleanSummary, parts: [DeveloperPart]) {
        let commands = Dictionary(uniqueKeysWithValues: parts.filter(\.method.isCommand).map { ($0.id, $0) })
        for i in summary.outcomes.indices where summary.outcomes[i].skipped == nil {
            guard let part = commands[summary.outcomes[i].id] else { continue }
            summary.outcomes[i].freedBytes = part.bytes
            summary.outcomes[i].removedItems = part.items
        }
    }

    /// Docker's data is inside its own disk, so the engine cannot measure what a prune
    /// freed. Docker is asked again instead, and the difference is what was freed.
    private func settleDocker(_ summary: inout CleanSummary, parts: [DeveloperPart]) async {
        let docker = Dictionary(uniqueKeysWithValues: parts.filter(Self.isDocker).map { ($0.id, $0) })
        let ran = summary.outcomes.indices.filter {
            docker[summary.outcomes[$0].id] != nil && summary.outcomes[$0].skipped == nil && summary.outcomes[$0].failures.isEmpty
        }
        guard !ran.isEmpty else { return }
        let after = await ContainerScanner(context: context).dockerUsage().usage
        for i in ran {
            guard let part = docker[summary.outcomes[i].id] else { continue }
            // If Docker does not answer afterwards, the figure from the scan is the best that
            // is known: the command reported no error.
            let left = after.map { Self.remaining(part.id, in: $0) } ?? (0, 0)
            summary.outcomes[i].freedBytes = max(part.bytes - left.bytes, 0)
            summary.outcomes[i].removedItems = max(part.items - left.items, 0)
        }
    }

    static func isDocker(_ part: DeveloperPart) -> Bool {
        if case .command(let tool, _) = part.method { return tool == "docker" }
        return false
    }

    /// What is still there of a Docker row after its prune.
    static func remaining(_ partID: String, in usage: DockerUsage) -> (bytes: Int64, items: Int) {
        switch partID {
        case "containers.images":
            (usage.images.reclaimableBytes, usage.unusedImages ?? usage.images.unused)
        case "containers.stopped":
            (usage.containers.reclaimableBytes, usage.stoppedContainers ?? usage.containers.unused)
        case "containers.buildCache":
            (usage.buildCache.reclaimableBytes, usage.buildCache.unused)
        case "containers.volumes":
            (usage.anonymousVolumes?.bytes ?? usage.volumes.reclaimableBytes,
             usage.anonymousVolumes?.count ?? usage.volumes.unused)
        default:
            (0, 0)
        }
    }
}
