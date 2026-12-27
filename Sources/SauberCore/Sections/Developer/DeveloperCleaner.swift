import Foundation

/// Removes what is selected in the Developer section. Everything goes through the clean
/// engine; this type only decides, right before, what must be left alone after all. Time has
/// passed since the scan: a daemon or a build may be running, a server may have been started
/// from a build folder, a simulator or a container profile may be in use again.
public struct DeveloperCleaner: Sendable {
    public let context: AppContext
    /// Lists the command lines of running programs, or nil when it cannot. Tests replace it.
    let runningCommands: @Sendable () async -> [String]?
    /// How long to wait for Gradle daemons to exit after they were told to stop.
    var daemonWait: Duration = .seconds(10)

    public init(context: AppContext) {
        self.init(context: context, runningCommands: { await RunningCommands.list(context.env) })
    }

    init(context: AppContext, runningCommands: @escaping @Sendable () async -> [String]?) {
        self.context = context
        self.runningCommands = runningCommands
    }

    static let gradlePartID = "packages.gradle"
    static let uvPartID = "packages.uv"
    static let derivedDataPartID = "xcode.derivedData"

    /// Removes the parts of `report` that `selection` covers. With `dryRun` nothing is
    /// changed and the summary says what would be freed.
    public func clean(
        _ report: DeveloperReport, selection: [String: DeveloperSelection], dryRun: Bool = false,
        logTitle: String = L("Clean Developer"), stop: CleanStop? = nil,
        progress: (@Sendable (CleanProgress) -> Void)? = nil
    ) async -> CleanSummary {
        let parts = report.selectedParts(selection)
        guard !context.isDemo, !parts.isEmpty else { return CleanSummary(dryRun: dryRun) }

        var requests: [CleanRequest] = []
        var skipped: [CleanOutcome] = []
        func skip(_ part: DeveloperPart, _ why: String) {
            skipped.append(CleanOutcome(id: part.id, section: .developer, title: part.title, skipped: why))
        }

        // What is running, and what simctl, Docker and Colima say now, is only asked when
        // something selected depends on it.
        let needsRunning = parts.contains { part in
            [
                "packages.", "build.", "ai.", WorktreeScanner.rowPrefix, VirtualMachineScanner.partPrefix, "emulators.",
                ContainerScanner.orphanDiskPrefix,
            ].contains { part.id.hasPrefix($0) } || part.id == Self.derivedDataPartID
        }
        var running: [String]? = needsRunning && !dryRun ? await runningCommands() : []
        let env = context.env
        let folders = running.map { CommandText($0 + RunningCommands.backgroundJobs(env)) }
        let state = dryRun ? CurrentState() : await currentState(for: parts)
        let exclusions = DeveloperExclusions(env: env, settings: context.settings.value)

        for part in parts {
            if part.method.isCommand, let excluded = part.paths.first(where: exclusions.touches) {
                // The engine cannot see what a tool's own command removes.
                skip(part, L("an exclusion in Settings protects \(env.display(excluded))"))
            } else if dryRun {
                requests.append(part.request())
            } else if part.id == Self.gradlePartID {
                if let why = await stopGradleDaemons(&running, part) {
                    skip(part, why)
                } else {
                    requests.append(part.request())
                }
            } else if part.id == Self.derivedDataPartID || part.id.hasPrefix("packages.") {
                if let why = Self.inUse(part, running: running) { skip(part, why) } else { requests.append(part.request()) }
            } else if part.id.hasPrefix(WorktreeScanner.rowPrefix) {
                // Asked again now: a program may have started in it since the scan. Whether
                // something in it is unsaved, git checks itself when it removes it.
                if folders.map({ part.paths.contains(where: $0.names) }) ?? true {
                    skip(part, L("a program is running in it"))
                } else if let operation = part.paths.lazy.compactMap(WorktreeScanner.operation(in:)).first {
                    // git removes a worktree in the middle of a rebase or a bisect without a word.
                    // "A rebase" in the middle of a sentence: only its first letter changes.
                    skip(part, L("\(operation.prefix(1).lowercased() + operation.dropFirst()) is in progress in it"))
                } else {
                    requests.append(part.request())
                }
            } else if part.id.hasPrefix("build.") {
                if let why = Self.buildFolderInUse(part, folders) { skip(part, why) } else { requests.append(part.request()) }
            } else if VirtualMachineScanner.kind(of: part) != nil {
                // Asked again now: a machine may have been started since the scan.
                let machines = VirtualMachineScanner(context: context, running: running)
                if let why = machines.problem(with: part, listings: state.machines) { skip(part, why) } else { requests.append(part.request()) }
            } else if part.id.hasPrefix(EmulatorScanner.snapshotPrefix) || part.id.hasPrefix(EmulatorScanner.devicePrefix) {
                if let why = EmulatorScanner(context: context, running: running).problem(with: part) {
                    skip(part, why)
                } else {
                    requests.append(part.request())
                }
            } else if part.id.hasPrefix(ContainerScanner.orphanDiskPrefix) {
                let why = ContainerScanner(context: context).orphanDiskProblem(part, profiles: state.profiles, running: running)
                if let why { skip(part, why) } else { requests.append(part.request()) }
            } else if let why = state.problem(with: part) {
                skip(part, why)
            } else if part.id.hasPrefix("ai.sessions:") || part.id.hasPrefix("ai.models:") {
                if let why = ownerInUse(part, running: running) { skip(part, why) } else { requests.append(part.request()) }
            } else if part.id.hasPrefix("ai.caches:") {
                switch agentRequest(part, running: running) {
                case .success(let request): requests.append(request)
                case .failure(let why): skip(part, why.text)
                }
            } else {
                requests.append(part.request())
            }
        }

        var summary = await context.engine.run(requests, dryRun: dryRun, logTitle: logTitle, stop: stop, progress: progress)
        if dryRun {
            settleDryRun(&summary, parts: parts)
        } else {
            await settleDocker(&summary, parts: parts)
            settleRuntimes(&summary, parts: parts)
        }
        summary.outcomes += skipped
        summary.freedBytes = summary.outcomes.reduce(0) { $0 + $1.freedBytes }
        summary.removedItems = summary.outcomes.reduce(0) { $0 + $1.removedItems }
        return summary
    }

    // MARK: - What is in use now

    /// Why a package cache or DerivedData must be left alone, or nil when nothing runs from
    /// it. Xcode itself is checked by the engine; a build started in Terminal is not an app.
    static func inUse(_ part: DeveloperPart, running: [String]?) -> String? {
        guard let running else { return L("Sauber could not check which programs are running") }
        if part.id == derivedDataPartID, RunningCommands.hasProgram("xcodebuild", in: running) {
            return L("xcodebuild is running")
        }
        if part.id == gradlePartID {
            if RunningCommands.hasGradleBuild(running) { return L("a Gradle build is running") }
            // An idle daemon is stopped right before the clean.
            if RunningCommands.hasGradleDaemon(running) { return nil }
        }
        // `uv run` holds a lock on the cache for as long as the program it started runs, and
        // `uv cache clean` waits for that lock.
        if part.id == uvPartID, let uv = ["uv", "uvx"].first(where: { RunningCommands.hasProgram($0, in: running) }) {
            return L("\(uv) is running")
        }
        // pnpm keeps what is in use itself.
        guard part.id != "packages.pnpm" else { return nil }
        let text = CommandText(running)
        // For a command the first path is the cache. What Sauber removes itself is all of them.
        let paths = part.method.isCommand ? Array(part.paths.prefix(1)) : part.paths
        return paths.contains(where: text.names) ? L("a running program uses it") : nil
    }

    /// Why a build folder must stay: something runs from it, a background job starts from it,
    /// a repository was checked out in it, or, if it was offered as stale, its project was
    /// worked on since the scan.
    static func buildFolderInUse(_ part: DeveloperPart, _ commands: CommandText?) -> String? {
        guard let commands else { return L("Sauber could not check which programs are running") }
        for path in part.paths {
            if commands.names(path) { return L("a program runs from it") }
            if BuildFolderFinder.holdsRepository(path) { return L("it has a source code repository in it") }
            guard part.stale else { continue }
            if commands.names(path.deletingLastPathComponent()) { return L("its project is in use") }
            if let modified = part.modified, BuildFolderFinder.changed(path, since: modified) {
                return L("its project changed since the scan")
            }
        }
        return nil
    }

    /// Conversations are not moved away from under the agent that is writing them, nor models
    /// from under the program that runs them.
    private func ownerInUse(_ part: DeveloperPart, running: [String]?) -> String? {
        guard let running else { return L("Sauber could not check which programs are running") }
        let path = String(part.id.drop { $0 != ":" }.dropFirst())
        let programs = AIToolScanner.sessionFolders.first { $0.path == path }?.programs
            ?? AIToolScanner.modelFolders.first { $0.path == path }?.programs ?? []
        return programs.first { RunningCommands.hasProgram($0, in: running) }.map { L("\($0) is running") }
    }

    /// What the tools say right before a clean about the things they own.
    struct CurrentState {
        /// Nil when simctl was not asked or did not answer.
        var devices: [SimulatorDevice]?
        var profiles: [ColimaProfile]?
        var runtimes: [SimulatorRuntime]?
        /// What Lume, Lima and Tart say they have, for the ones that were asked.
        var machines = MachineListings()
        /// Why Docker must not be told to remove anything, by context ("" is the current one).
        var dockerProblems: [String: String] = [:]

        func problem(with part: DeveloperPart) -> String? {
            if part.id.hasPrefix("xcode.simulators.") {
                guard let devices else { return L("the simulators could not be listed again") }
                let udid = part.id.dropFirst("xcode.simulators.".count)
                guard let device = devices.first(where: { $0.udid == udid }) else { return L("it is no longer there") }
                if device.state != "Shutdown" { return L("it is running") }
                if part.stale, let used = device.lastUsed, let known = part.modified,
                   used > known.addingTimeInterval(1) {
                    return L("it was used since the scan")
                }
            } else if part.id.hasPrefix(XcodeScanner.runtimePrefix) {
                guard let runtimes else { return L("the simulator runtimes could not be listed again") }
                let key = part.id.dropFirst(XcodeScanner.runtimePrefix.count)
                guard let runtime = runtimes.first(where: { $0.key == key }) else { return L("it is no longer there") }
                guard runtime.state == "Ready", runtime.deletable else { return L("it cannot be deleted right now") }
                guard let devices else { return L("the simulators could not be listed again") }
                let made = devices.filter { $0.runtimeID == runtime.identifier }
                if made.contains(where: { $0.state != "Shutdown" }) { return L("a simulator that uses it is running") }
                // It was offered as unused. Chosen by hand, it may go with simulators made for it.
                if part.stale {
                    if !made.isEmpty { return L("a simulator was made for it since the scan") }
                    if let used = runtime.lastUsed, let known = part.modified, used > known.addingTimeInterval(1) {
                        return L("it was used since the scan")
                    }
                }
            } else if part.id.hasPrefix("containers.colima.") {
                guard let profiles else { return L("the Colima profiles could not be listed again") }
                let name = part.id.dropFirst("containers.colima.".count)
                guard let profile = profiles.first(where: { $0.name == name }) else { return L("it is no longer there") }
                if !profile.isStopped { return L("it is running") }
            } else if DeveloperCleaner.isDocker(part) {
                return dockerProblems[ContainerScanner.place(of: part) ?? ""]
            }
            return nil
        }
    }

    private func currentState(for parts: [DeveloperPart]) async -> CurrentState {
        var state = CurrentState()
        let hasRuntimes = parts.contains { $0.id.hasPrefix(XcodeScanner.runtimePrefix) }
        if hasRuntimes || parts.contains(where: { $0.id.hasPrefix("xcode.simulators.") }) {
            state.devices = await XcodeScanner(context: context).listDevices()
        }
        if hasRuntimes { state.runtimes = await XcodeScanner(context: context).listRuntimes() }
        if parts.contains(where: { $0.id.hasPrefix("containers.colima.") || $0.id.hasPrefix(ContainerScanner.orphanDiskPrefix) }) {
            state.profiles = await ContainerScanner(context: context).colimaProfiles()
        }
        let kinds = Set(parts.compactMap(VirtualMachineScanner.kind(of:)).filter { $0.tool != nil })
        if !kinds.isEmpty {
            state.machines = await VirtualMachineScanner(context: context).listings(only: kinds)
        }
        for place in Set(parts.filter(Self.isDocker).map { ContainerScanner.place(of: $0) ?? "" }) {
            state.dockerProblems[place] = await ContainerScanner(context: context).dockerProblem(context: place.isEmpty ? nil : place)
        }
        return state
    }

    // MARK: - Gradle

    /// Makes sure nothing is using the Gradle cache. Returns why the cache must be left
    /// alone, or nil when it may be emptied. A build in progress is never interrupted: only
    /// daemons that sit idle between builds are told to stop.
    private func stopGradleDaemons(_ running: inout [String]?, _ part: DeveloperPart) async -> String? {
        guard let commands = running else { return L("Sauber could not check for a running Gradle daemon") }
        if let why = Self.inUse(part, running: commands) { return why }
        guard RunningCommands.hasGradleDaemon(commands) else { return nil }

        // `gradle --stop` reaches the daemons of its own version. The versions projects use
        // were downloaded by their wrapper, so each daemon is stopped by its own Gradle.
        var asked = false
        if context.env.tool("gradle") != nil {
            let stop = CleanRequest(
                id: "packages.gradle.stop", section: .developer, title: L("Stop Gradle daemons"), paths: [],
                method: .command(tool: "gradle", arguments: ["--stop"]))
            _ = await context.engine.run([stop], logTitle: L("Stop Gradle daemons"))
            asked = true
        }
        for daemon in RunningCommands.gradleDaemons(commands) {
            guard let gradle = wrapperGradle(daemon.version) else { continue }
            var environment = DeveloperTools.environment(context.env)
            if FSScan.isFolder(URL(fileURLWithPath: daemon.java)) { environment["JAVA_HOME"] = daemon.java }
            _ = try? await ProcessRunner.run(
                gradle, ["--stop"], environment: environment, currentDirectory: URL(fileURLWithPath: "/"), timeout: 30)
            asked = true
        }
        guard asked else { return L("A Gradle daemon is running and gradle is not installed to stop it") }

        // A daemon takes a moment to exit, and Kotlin's own daemon, which runs from jars in
        // the cache, a little longer. What is still there after that keeps the cache.
        let deadline = ContinuousClock.now + daemonWait
        while true {
            running = await runningCommands()
            guard let now = running else { return L("Sauber could not check for a running Gradle daemon") }
            let why = RunningCommands.hasGradleDaemon(now) ? L("A Gradle daemon is still running") : Self.inUse(part, running: now)
            guard let why else { return nil }
            if ContinuousClock.now >= deadline { return why }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// The `gradle` command a project's wrapper downloaded for a version:
    /// "~/.gradle/wrapper/dists/gradle-8.14.9-bin/<hash>/gradle-8.14.9/bin/gradle".
    private func wrapperGradle(_ version: String) -> URL? {
        let dists = context.env.expand("~/.gradle/wrapper/dists")
        for kind in ["bin", "all"] {
            for copy in FSScan.children(dists.appendingPathComponent("gradle-\(version)-\(kind)")) {
                let gradle = copy.appendingPathComponent("gradle-\(version)/bin/gradle")
                if FileManager.default.isExecutableFile(atPath: gradle.path) { return gradle }
            }
        }
        return nil
    }

    // MARK: - Agents

    struct Reason: Error { var text: String }

    /// The request for a part of "Agent caches and logs", checked once more against what is
    /// running now: time has passed since the scan.
    private func agentRequest(_ part: DeveloperPart, running: [String]?) -> Result<CleanRequest, Reason> {
        guard let running else { return .failure(Reason(text: L("Sauber could not check which agents are running"))) }
        let env = context.env
        let path = String(part.id.dropFirst("ai.caches:".count))
        var request = part.request()

        if part.paths.contains(where: FolderContents.holdsBrowserProfile) {
            return .failure(Reason(text: L("it has a browser profile with sign-ins in it")))
        }
        if let folder = AIToolScanner.cacheFolders.first(where: { $0.path == path }), let program = folder.program {
            if RunningCommands.hasProgram(program, in: running) || RunningCommands.uses(env.expand(folder.path), in: running) {
                return .failure(Reason(text: L("\(program) is running")))
            }
        }
        if let folder = AIToolScanner.versionFolders.first(where: { $0.path == path }) {
            // An update since the scan may have moved the command to another version, too.
            let old = Set(AIToolScanner(context: context, running: running).oldVersions(folder).map(\.path))
            request.paths = request.paths.filter { old.contains($0.path) }
            if request.paths.isEmpty { return .failure(Reason(text: L("Every old version is in use"))) }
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

    /// A simulator runtime is kept by the system, in no folder the engine could measure.
    /// When simctl reported no error, what it said the runtime takes is what was freed.
    private func settleRuntimes(_ summary: inout CleanSummary, parts: [DeveloperPart]) {
        let runtimes = Dictionary(uniqueKeysWithValues: parts.filter { $0.id.hasPrefix(XcodeScanner.runtimePrefix) }.map { ($0.id, $0) })
        for i in summary.outcomes.indices where summary.outcomes[i].skipped == nil && summary.outcomes[i].failures.isEmpty {
            guard let part = runtimes[summary.outcomes[i].id] else { continue }
            summary.outcomes[i].freedBytes = part.bytes
            summary.outcomes[i].removedItems = 1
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
        var after: [String: DockerUsage] = [:]
        for place in Set(ran.compactMap { docker[summary.outcomes[$0].id] }.map { ContainerScanner.place(of: $0) ?? "" }) {
            after[place] = await ContainerScanner(context: context).dockerUsage(context: place.isEmpty ? nil : place).usage
        }
        for i in ran {
            guard let part = docker[summary.outcomes[i].id] else { continue }
            // If Docker does not answer afterwards, the figure from the scan is the best that
            // is known: the command reported no error.
            let left = after[ContainerScanner.place(of: part) ?? ""].map { Self.remaining(part.id, in: $0) } ?? (0, 0)
            summary.outcomes[i].freedBytes = max(part.bytes - left.bytes, 0)
            summary.outcomes[i].removedItems = max(part.items - left.items, 0)
        }
    }

    static func isDocker(_ part: DeveloperPart) -> Bool {
        if case .command(let tool, _) = part.method { return tool == "docker" }
        return false
    }

    /// What is still there of a Docker row after its prune.
    static func remaining(_ id: String, in usage: DockerUsage) -> (bytes: Int64, items: Int) {
        // "containers.images@colima-two": the same row, in another context.
        let partID = id.split(separator: "@", maxSplits: 1).first.map(String.init) ?? id
        if partID.hasPrefix("containers.namedVolumes:") {
            let name = partID.dropFirst("containers.namedVolumes:".count)
            return usage.unusedNamedVolumes?.first { $0.name == name }.map { ($0.bytes, 1) } ?? (0, 0)
        }
        if partID.hasPrefix("containers.image:") {
            let image = partID.dropFirst("containers.image:".count)
            return usage.unusedTaggedImages?.first { $0.id == image }.map { ($0.bytes, 1) } ?? (0, 0)
        }
        if partID.hasPrefix(ContainerScanner.volumePartPrefix) {
            let name = partID.dropFirst(ContainerScanner.volumePartPrefix.count)
            return usage.unusedVolumes?.first { $0.name == name }.map { ($0.bytes, 1) } ?? (0, 0)
        }
        return switch partID {
        case "containers.images":
            (usage.untaggedImages?.bytes ?? 0, usage.untaggedImages?.count ?? 0)
        case "containers.taggedImages":
            usage.unusedTagged
        case "containers.buildCache":
            (usage.buildCache.reclaimableBytes, usage.buildCache.unused)
        default:
            (0, 0)
        }
    }
}
