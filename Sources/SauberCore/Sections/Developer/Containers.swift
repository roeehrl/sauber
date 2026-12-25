import Foundation

/// What Docker says it holds, read from `docker system df`.
struct DockerUsage: Sendable, Equatable {
    /// One line of the summary: images, containers, volumes or the build cache.
    struct Kind: Sendable, Equatable {
        var total = 0
        var active = 0
        var sizeBytes: Int64 = 0
        var reclaimableBytes: Int64 = 0

        var unused: Int { max(total - active, 0) }
    }

    var images = Kind()
    var containers = Kind()
    var volumes = Kind()
    var buildCache = Kind()
    /// Unused volumes without a name, the ones `docker volume prune` removes. Nil when the
    /// detailed listing was not available.
    var anonymousVolumes: (count: Int, bytes: Int64)?
    var unusedImages: Int?
    var stoppedContainers: Int?

    static func == (a: DockerUsage, b: DockerUsage) -> Bool {
        a.images == b.images && a.containers == b.containers && a.volumes == b.volumes && a.buildCache == b.buildCache
            && a.anonymousVolumes?.count == b.anonymousVolumes?.count && a.anonymousVolumes?.bytes == b.anonymousVolumes?.bytes
            && a.unusedImages == b.unusedImages && a.stoppedContainers == b.stoppedContainers
    }

    /// Reads `docker system df --format json`: one JSON object per line, every value a
    /// string. Nil when no line could be read.
    static func parseSummary(_ text: String) -> DockerUsage? {
        var usage = DockerUsage()
        var seen = false
        for line in text.split(whereSeparator: \.isNewline) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = object["Type"] as? String
            else { continue }
            var kind = Kind()
            kind.total = Self.int(object["TotalCount"])
            kind.active = Self.int(object["Active"])
            kind.sizeBytes = (object["Size"] as? String).flatMap(DockerSize.bytes) ?? 0
            kind.reclaimableBytes = (object["Reclaimable"] as? String).flatMap(DockerSize.bytes) ?? 0
            switch type {
            case "Images": usage.images = kind
            case "Containers": usage.containers = kind
            case "Local Volumes": usage.volumes = kind
            case "Build Cache": usage.buildCache = kind
            default: continue
            }
            seen = true
        }
        return seen ? usage : nil
    }

    /// Adds what `docker system df -v --format json` knows: which volumes have no name and
    /// no container, how many images no container uses, how many containers are stopped.
    mutating func addDetails(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let volumes = object["Volumes"] as? [[String: Any]] {
            var count = 0
            var bytes: Int64 = 0
            for v in volumes {
                let labels = v["Labels"] as? String ?? ""
                guard Self.int(v["Links"]) == 0, (v["Links"] as? String) != "N/A",
                      labels.contains("com.docker.volume.anonymous")
                else { continue }
                count += 1
                bytes += (v["Size"] as? String).flatMap(DockerSize.bytes) ?? 0
            }
            anonymousVolumes = (count, bytes)
        }
        if let images = object["Images"] as? [[String: Any]] {
            unusedImages = images.filter { ($0["Containers"] as? String) == "0" }.count
        }
        if let containers = object["Containers"] as? [[String: Any]] {
            let stopped: Set<String> = ["exited", "created", "dead"]
            stoppedContainers = containers.filter { stopped.contains(($0["State"] as? String ?? "").lowercased()) }.count
        }
    }

    private static func int(_ value: Any?) -> Int {
        if let s = value as? String { return Int(s) ?? 0 }
        if let n = value as? Int { return n }
        return 0
    }
}

/// A Colima profile as `colima list -j` describes it.
struct ColimaProfile: Sendable, Equatable {
    var name: String
    var status: String

    var isStopped: Bool { status.lowercased() == "stopped" }

    /// The name of the virtual machine behind the profile.
    var instance: String { name == "default" ? "colima" : "colima-" + name }

    /// A profile name becomes an argument of `colima delete`, so only plain names pass.
    var hasPlainName: Bool {
        guard let first = name.unicodeScalars.first, CharacterSet.alphanumerics.contains(first), name.count <= 64 else {
            return false
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return name.unicodeScalars.allSatisfy(allowed.contains) && !name.contains("..")
    }

    /// Reads `colima list -j`: one JSON object per line.
    static func parse(_ text: String) -> [ColimaProfile] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let name = object["name"] as? String, let status = object["status"] as? String
            else { return nil }
            return ColimaProfile(name: name, status: status)
        }
    }
}

/// Finds what containers leave behind: Docker's unused images, stopped containers and
/// volumes, and Colima profiles that are stopped. Docker is only asked, with a short
/// timeout; if it does not answer, nothing of it is offered.
struct ContainerScanner: Sendable {
    let context: AppContext
    let tools: DeveloperTools

    static let notRunning = "Docker is not running, so there is nothing to clean here."
    static let elsewhere = "Docker is connected to another computer, so nothing of it is offered."
    static let unknownPlace = "Docker did not say which computer it is connected to, so nothing of it is offered."
    static let noAnswer = "Docker did not answer in time, so nothing of it is offered."

    init(context: AppContext) {
        self.context = context
        self.tools = DeveloperTools(env: context.env)
    }

    func scan(progress: @escaping @Sendable (String) -> Void) async -> DeveloperGroup {
        async let docker = dockerRows(progress: progress)
        async let colima = colimaRow(progress: progress)
        let (d, c) = await (docker, colima)
        return DeveloperGroup(id: .containers, rows: d.rows + [c].compactMap { $0 }, note: d.note)
    }

    // MARK: - Docker

    /// Why Docker's data may not be offered or cleaned: the `docker` command can be connected
    /// to a server somewhere else (`docker context use`, DOCKER_HOST), and a prune would then
    /// remove that computer's images and containers. Nil when it works on this Mac.
    func dockerProblem() async -> String? {
        let ask = ["context", "inspect", "--format", "{{.Endpoints.docker.Host}}"]
        guard let answer = await tools.run("docker", ask, timeout: 15), !answer.trimmed.isEmpty else {
            return Self.unknownPlace
        }
        return Self.isOnThisMac(answer.trimmed) ? nil : Self.elsewhere
    }

    /// Whether a Docker address is a socket or a port of this Mac.
    static func isOnThisMac(_ address: String) -> Bool {
        if address.hasPrefix("unix://") { return true }
        guard address.hasPrefix("tcp://"), let host = URLComponents(string: address)?.host else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    /// The Colima profiles there are right now, or nil when Colima does not say.
    func colimaProfiles() async -> [ColimaProfile]? {
        guard let listing = await tools.run("colima", ["list", "-j"], timeout: 15) else { return nil }
        return ColimaProfile.parse(listing.text)
    }

    /// What Docker holds right now, or why that is not known.
    func dockerUsage() async -> (usage: DockerUsage?, note: String?) {
        guard tools.has("docker") else { return (nil, nil) }
        if let problem = await dockerProblem() { return (nil, problem) }
        // Docker adds up every image and volume to answer, which takes a while on a busy Mac.
        // The rest of the scan goes on in the meantime.
        guard let summary = await tools.attempt("docker", ["system", "df", "--format", "json"], timeout: 45) else {
            return (nil, Self.noAnswer)
        }
        guard summary.ok, var usage = DockerUsage.parseSummary(summary.text) else {
            return (nil, Self.notRunning)
        }
        if let details = await tools.run("docker", ["system", "df", "-v", "--format", "json"], timeout: 45) {
            usage.addDetails(details.stdout)
        }
        return (usage, nil)
    }

    func dockerRows(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> (rows: [DeveloperRow], note: String?) {
        guard tools.has("docker") else { return ([], nil) }
        progress("docker system df")
        let (found, note) = await dockerUsage()
        guard let usage = found else { return ([], note) }
        return (Self.rows(for: usage), nil)
    }

    static func rows(for usage: DockerUsage) -> [DeveloperRow] {
        var rows: [DeveloperRow] = []
        func row(
            _ id: String, _ title: String, _ arguments: [String], bytes: Int64, items: Int, holdsData: Bool = false,
            why: String, whatHappens: String
        ) {
            guard bytes > 0 else { return }
            let method = CleanMethod.command(tool: "docker", arguments: arguments)
            rows.append(DeveloperRow(
                id: "containers." + id, title: title, detail: method.commandLine ?? "",
                parts: [DeveloperPart(
                    id: "containers." + id, title: title, paths: [], method: method, bytes: bytes, items: max(items, 1))],
                holdsData: holdsData, why: why, whatHappens: whatHappens))
        }
        row("images", "Unused images", ["image", "prune", "-a", "-f"],
            bytes: usage.images.reclaimableBytes, items: usage.unusedImages ?? usage.images.unused,
            why: "Images no container uses. Docker pulls or builds them again when one is needed.",
            whatHappens: "Docker removes every image that no container uses.")
        row("stopped", "Stopped containers", ["container", "prune", "-f"],
            bytes: usage.containers.reclaimableBytes, items: usage.stoppedContainers ?? usage.containers.unused,
            why: "Containers that have exited. Their images stay, so they can be started fresh.",
            whatHappens: "Docker removes every stopped container.")
        row("buildCache", "Build cache", ["builder", "prune", "-f"],
            bytes: usage.buildCache.reclaimableBytes, items: usage.buildCache.unused,
            why: "Layers kept from earlier image builds. The next build makes them again.",
            whatHappens: "Docker removes the build cache that nothing uses.")
        // `docker volume prune` removes volumes without a name; the detailed listing says
        // how much that is. Without it the figure is all unused volumes.
        row("volumes", "Unused volumes", ["volume", "prune", "-f"],
            bytes: usage.anonymousVolumes?.bytes ?? usage.volumes.reclaimableBytes,
            items: usage.anonymousVolumes?.count ?? usage.volumes.unused, holdsData: true,
            why: "Volumes keep what containers wrote: databases, uploads. Nothing recreates that.",
            whatHappens: "Docker removes the volumes no container uses.")
        return rows
    }

    // MARK: - Colima

    /// Where Colima keeps its profiles: `~/.colima`, or `~/.config/colima` on newer setups.
    func colimaHome() -> URL? {
        let env = context.env
        return ["~/.colima", "~/.config/colima"].map(env.expand).first { FSScan.isFolder($0) }
    }

    /// The folders that hold a profile: its virtual machine, its data disk and its settings.
    func colimaFolders(_ profile: ColimaProfile, home: URL, withData: Bool) -> [URL] {
        var folders = [home.appendingPathComponent("_lima/" + profile.instance)]
        if withData { folders.append(home.appendingPathComponent("_lima/_disks/" + profile.instance)) }
        folders.append(home.appendingPathComponent(profile.name))
        return folders.filter { FSScan.exists($0) }
    }

    func colimaRow(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> DeveloperRow? {
        let env = context.env
        let exclusions = DeveloperExclusions(env: env, settings: context.settings.value)
        guard tools.has("colima"), let home = colimaHome(), !exclusions.covers(home) else { return nil }
        progress("colima list")
        guard let profiles = await colimaProfiles() else { return nil }
        let stopped = profiles.filter { $0.isStopped && $0.hasPlainName }
        guard !stopped.isEmpty else { return nil }

        // Newer Colima keeps a profile's data disk unless it is told to delete it too.
        let help = await tools.run("colima", ["delete", "--help"], timeout: 8)
        let withData = help?.text.contains("--data") ?? false

        var parts: [DeveloperPart] = []
        for profile in stopped {
            let folders = colimaFolders(profile, home: home, withData: withData)
            // Colima would not know that something in here is excluded.
            guard !folders.contains(where: exclusions.touches) else { continue }
            let measure = folders.reduce(FSMeasure.zero) { var m = $0; m.add(FSScan.measure($1)); return m }
            guard measure.bytes > 0 else { continue }
            let arguments = ["delete", profile.name] + (withData ? ["--data"] : []) + ["-f"]
            parts.append(DeveloperPart(
                id: "containers.colima." + profile.name, title: "Colima profile \(profile.name)", paths: folders,
                method: .command(tool: "colima", arguments: arguments), bytes: measure.bytes,
                items: max(measure.files, 1), modified: measure.newest))
        }
        guard !parts.isEmpty else { return nil }
        parts.sort { $0.bytes > $1.bytes }
        let commands = parts.compactMap(\.method.commandLine).joined(separator: "; ")
        return DeveloperRow(
            id: "containers.colima", title: parts.count == 1 ? "Stopped Colima profile" : "Stopped Colima profiles",
            detail: commands, parts: parts, holdsData: true,
            why: "A stopped profile still has its virtual disk, with every image and volume in it.",
            whatHappens: withData
                ? "Colima deletes each profile together with its disk."
                : "Colima deletes each profile.")
    }
}
