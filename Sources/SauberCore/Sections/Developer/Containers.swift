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

    /// A volume no container uses.
    struct Volume: Sendable, Equatable {
        var name: String
        var bytes: Int64
        /// The Compose project that made it, if one did.
        var project: String? = nil
    }

    /// An image with a tag that no container uses.
    struct Image: Sendable, Equatable {
        var id: String
        /// Its names, "repository:tag".
        var names: [String]
        var bytes: Int64
        var created: Date?
    }

    /// Images without a tag that no container uses, the ones `docker image prune` removes.
    struct Untagged: Sendable, Equatable {
        var count = 0
        var bytes: Int64 = 0
    }

    // What only the detailed listing says. All nil when it was not available.
    var unusedVolumes: [Volume]?
    var untaggedImages: Untagged?
    var unusedImages: Int?
    /// The IDs of the containers that have exited.
    var stoppedContainers: [String]?
    /// Volumes with a name of their own that no container uses.
    var unusedNamedVolumes: [Volume]?
    /// The unused images with a tag, one by one.
    var unusedTaggedImages: [Image]?
    /// What each container wrote inside itself, by ID.
    var containerBytes: [String: Int64] = [:]
    /// Every container's ID, running or not.
    var containerIDs: [String]?

    /// What an unused image with a tag takes: everything that is reclaimable but the images
    /// without one, which have a row of their own.
    var unusedTagged: (bytes: Int64, items: Int) {
        (max(images.reclaimableBytes - (untaggedImages?.bytes ?? 0), 0),
         max((unusedImages ?? images.unused) - (untaggedImages?.count ?? 0), 0))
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
    /// no container, which images have no tag and no container, which containers have
    /// exited.
    mutating func addDetails(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let volumes = object["Volumes"] as? [[String: Any]] {
            var anonymous: [Volume] = [], named: [Volume] = []
            for v in volumes {
                let labels = Self.labels(v["Labels"] as? String ?? "")
                guard let name = v["Name"] as? String, Self.isPlainName(name),
                      // Anything but a plain zero does not say that it is unused.
                      (v["Links"] as? String) == "0" || (v["Links"] as? Int) == 0
                else { continue }
                let volume = Volume(
                    name: name, bytes: (v["Size"] as? String).flatMap(DockerSize.bytes) ?? 0,
                    project: labels["com.docker.compose.project"])
                if labels["com.docker.volume.anonymous"] != nil { anonymous.append(volume) } else { named.append(volume) }
            }
            unusedVolumes = anonymous
            unusedNamedVolumes = named
        }
        if let images = object["Images"] as? [[String: Any]] {
            let unused = images.filter { ($0["Containers"] as? String) == "0" }
            unusedImages = unused.count
            // An image has a line for each of its names, and counts as untagged only when
            // none of them has a tag. A line that does not say is taken to have one.
            let tagged = Set(images.filter { ($0["Tag"] as? String) != "<none>" }.compactMap { $0["ID"] as? String })
            var untagged = Untagged()
            for image in unused where (image["Tag"] as? String) == "<none>" {
                if let id = image["ID"] as? String, tagged.contains(id) { continue }
                untagged.count += 1
                // What it shares with other images stays when it goes.
                let own = (image["UniqueSize"] as? String).flatMap(DockerSize.bytes)
                untagged.bytes += own ?? (image["Size"] as? String).flatMap(DockerSize.bytes) ?? 0
            }
            untagged.bytes = min(untagged.bytes, self.images.reclaimableBytes)
            untaggedImages = untagged

            // The unused ones with a tag, one entry per image with all of its names.
            var byID: [String: Image] = [:], order: [String] = []
            for image in unused {
                guard let id = image["ID"] as? String, tagged.contains(id), Self.isImageID(id) else { continue }
                if byID[id] == nil {
                    order.append(id)
                    let own = (image["UniqueSize"] as? String).flatMap(DockerSize.bytes)
                    byID[id] = Image(
                        id: id, names: [], bytes: own ?? (image["Size"] as? String).flatMap(DockerSize.bytes) ?? 0,
                        created: (image["CreatedAt"] as? String).flatMap(DockerDate.listed))
                }
                // Every name it has must go for the image to go: its tags, and what it was pulled as.
                guard let repository = image["Repository"] as? String, repository != "<none>" else { continue }
                if let tag = image["Tag"] as? String, tag != "<none>" {
                    byID[id]?.names.append(repository + ":" + tag)
                } else if let digest = image["Digest"] as? String, digest.hasPrefix("sha256:") {
                    byID[id]?.names.append(repository + "@" + digest)
                }
            }
            // An image with a name that cannot be an argument is left to the user.
            unusedTaggedImages = order.compactMap { byID[$0] }.filter { !$0.names.isEmpty && $0.names.allSatisfy(Self.isImageName) }
        }
        if let containers = object["Containers"] as? [[String: Any]] {
            let stopped: Set<String> = ["exited", "created", "dead"]
            stoppedContainers = containers
                .filter { stopped.contains(($0["State"] as? String ?? "").lowercased()) }
                .compactMap { $0["ID"] as? String }
                .filter(Self.isPlainName)
            containerIDs = containers.compactMap { $0["ID"] as? String }.filter(Self.isPlainName)
            for container in containers {
                guard let id = container["ID"] as? String, let size = (container["Size"] as? String).flatMap(DockerSize.bytes) else { continue }
                containerBytes[id] = size
            }
        }
    }

    /// Docker prints labels as "a=1,b=2".
    static func labels(_ text: String) -> [String: String] {
        var found: [String: String] = [:]
        for pair in text.split(separator: ",") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            found[String(parts[0])] = parts.count > 1 ? String(parts[1]) : ""
        }
        return found
    }

    /// "sha256:" and hexadecimal digits, as Docker prints an image's ID.
    static func isImageID(_ id: String) -> Bool {
        let digits = id.hasPrefix("sha256:") ? id.dropFirst(7) : Substring(id)
        return !digits.isEmpty && digits.count <= 64 && digits.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// "registry.example:5000/team/shop:3": a name that can be an argument of `docker image rm`.
    static func isImageName(_ name: String) -> Bool {
        func isPlain(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
        guard let first = name.first, isPlain(first), name.count <= 512 else { return false }
        return name.allSatisfy { isPlain($0) || "_.-/:@".contains($0) }
    }

    /// A volume's name becomes an argument of `docker volume rm`, so only what Docker itself
    /// allows in a name passes: it cannot be taken for an option.
    static func isPlainName(_ name: String) -> Bool {
        func isPlain(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
        guard let first = name.first, isPlain(first), name.count <= 255 else { return false }
        return name.allSatisfy { isPlain($0) || "_.-".contains($0) }
    }

    private static func int(_ value: Any?) -> Int {
        if let s = value as? String { return Int(s) ?? 0 }
        if let n = value as? Int { return n }
        return 0
    }
}

/// The two ways Docker writes a date.
enum DockerDate {
    /// "2026-12-21T11:50:38.608801966Z", as `docker inspect` prints it. Year 1 means never.
    static func inspected(_ text: String) -> Date? {
        guard !text.hasPrefix("0001-") else { return nil }
        // Whole seconds are enough, and the formatter does not take nine decimals.
        var plain = text
        if let dot = text.firstIndex(of: "."), let zone = text[dot...].firstIndex(where: { "Z+-".contains($0) }) {
            plain = String(text[..<dot]) + String(text[zone...])
        }
        return ISO8601DateFormatter().date(from: plain)
    }

    /// "2026-12-25 14:13:55 +0200 IST", as the listings print it.
    static func listed(_ text: String) -> Date? {
        let parts = text.split(separator: " ")
        guard parts.count >= 3 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.date(from: parts[0...2].joined(separator: " "))
    }
}

/// A container as `docker container inspect` describes it.
struct DockerContainer: Sendable, Equatable {
    var id: String
    var name: String
    /// "running", "exited", "created", "dead", "paused", "restarting".
    var status: String
    var created: Date?
    /// Nil when it never started.
    var started: Date?
    var finished: Date?
    var exitCode = 0
    /// "no", "always", "unless-stopped" or "on-failure".
    var restart = "no"
    var labels: [String: String] = [:]

    var isStopped: Bool { ["exited", "created", "dead"].contains(status) }
    /// Docker starts it again by itself.
    var restarts: Bool { !["", "no"].contains(restart) }
    var project: String? { labels["com.docker.compose.project"] }
    /// The folder `docker compose up` was run in.
    var projectFolder: String? { labels["com.docker.compose.project.working_dir"] }
    /// Made by a test run with Testcontainers, which removes its containers when the run ends well.
    var isTest: Bool { labels["org.testcontainers"] == "true" }
    /// When it last did anything.
    var lastActive: Date? { finished ?? started ?? created }

    /// Reads `docker container inspect <id>...`: a JSON list.
    static func parse(_ data: Data) -> [DockerContainer]? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return list.compactMap { object in
            guard let id = object["Id"] as? String, DockerUsage.isPlainName(id),
                  let state = object["State"] as? [String: Any], let status = state["Status"] as? String
            else { return nil }
            let host = object["HostConfig"] as? [String: Any]
            let name = (object["Name"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return DockerContainer(
                id: id, name: name.isEmpty ? String(id.prefix(12)) : name, status: status.lowercased(),
                created: (object["Created"] as? String).flatMap(DockerDate.inspected),
                started: (state["StartedAt"] as? String).flatMap(DockerDate.inspected),
                finished: (state["FinishedAt"] as? String).flatMap(DockerDate.inspected),
                exitCode: state["ExitCode"] as? Int ?? 0,
                restart: ((host?["RestartPolicy"] as? [String: Any])?["Name"] as? String ?? "no").lowercased(),
                labels: (object["Config"] as? [String: Any])?["Labels"] as? [String: String] ?? [:])
        }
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

/// Finds what containers leave behind: Docker's unused images, stopped containers, build
/// cache and volumes, and Colima profiles that are stopped. Docker is only asked, with a short
/// timeout; if it does not answer, nothing of it is offered.
struct ContainerScanner: Sendable {
    let context: AppContext
    let tools: DeveloperTools

    static let notRunning = L("Docker is not running, so there is nothing to clean here.")
    static let elsewhere = L("Docker is connected to another computer, so nothing of it is offered.")
    static let unknownPlace = L("Docker did not say which computer it is connected to, so nothing of it is offered.")
    static let noAnswer = L("Docker did not answer in time, so nothing of it is offered.")
    static let noDetails = L("Docker did not list what it holds one by one, so untagged images, stopped containers and unused volumes are not shown.")
    static let noContainers = L("Docker did not describe its containers one by one, so none of them is offered.")
    /// A container counts as left behind only after this long: a test run or a build may still want it.
    static let settle: TimeInterval = 86_400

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
    func dockerProblem(context place: String? = nil) async -> String? {
        let ask = ["context", "inspect"] + [place].compactMap { $0 } + ["--format", "{{.Endpoints.docker.Host}}"]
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
    func dockerUsage(context place: String? = nil) async -> (usage: DockerUsage?, note: String?) {
        guard tools.has("docker") else { return (nil, nil) }
        if let problem = await dockerProblem(context: place) { return (nil, problem) }
        let at = Self.arguments(for: place)
        // Docker adds up every image and volume to answer, which takes a while on a busy Mac.
        // The rest of the scan goes on in the meantime.
        guard let summary = await tools.attempt("docker", at + ["system", "df", "--format", "json"], timeout: 45) else {
            return (nil, Self.noAnswer)
        }
        guard summary.ok, var usage = DockerUsage.parseSummary(summary.text) else {
            return (nil, Self.notRunning)
        }
        if let details = await tools.run("docker", at + ["system", "df", "-v", "--format", "json"], timeout: 45) {
            usage.addDetails(details.stdout)
        }
        return (usage, nil)
    }

    /// What tells `docker` which of its contexts to work on. Nothing for the current one.
    static func arguments(for place: String?) -> [String] {
        place.map { ["--context", $0] } ?? []
    }

    /// The context a part's command works on, or nil for the current one.
    static func place(of part: DeveloperPart) -> String? {
        guard case .command("docker", let arguments) = part.method, arguments.count > 1, arguments[0] == "--context" else { return nil }
        return arguments[1]
    }

    /// Every container of a context, described one by one. Nil when Docker does not say.
    func containers(_ ids: [String], context place: String?) async -> [DockerContainer]? {
        guard !ids.isEmpty else { return [] }
        guard let answer = await tools.run("docker", Self.arguments(for: place) + ["container", "inspect"] + ids, timeout: 30) else { return nil }
        return DockerContainer.parse(answer.stdout)
    }

    /// The other Docker contexts on this Mac that have a socket to talk to: a second Colima
    /// profile, Docker Desktop beside OrbStack. One that leads to the same socket as the
    /// current context is not read twice.
    func otherPlaces() async -> [String] {
        guard let listing = await tools.run("docker", ["context", "ls", "--format", "json"], timeout: 15) else { return [] }
        func socket(_ endpoint: String) -> String? {
            guard endpoint.hasPrefix("unix://") else { return nil }
            let path = String(endpoint.dropFirst(7))
            return FSScan.exists(URL(fileURLWithPath: path)) ? URL(fileURLWithPath: path).resolvingSymlinksInPath().path : nil
        }
        var entries: [(name: String, socket: String?, current: Bool)] = []
        for line in listing.text.split(whereSeparator: \.isNewline) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let name = object["Name"] as? String
            else { continue }
            entries.append((name, socket(object["DockerEndpoint"] as? String ?? ""), object["Current"] as? Bool ?? false))
        }
        var seen = Set(entries.filter(\.current).compactMap(\.socket))
        return entries.filter { !$0.current && DockerUsage.isPlainName($0.name) }.compactMap { entry in
            guard let socket = entry.socket, seen.insert(socket).inserted else { return nil }
            return entry.name
        }
    }

    /// What one context offers.
    private func rows(in place: String?) async -> (rows: [DeveloperRow], note: String?, kept: String?) {
        let (found, note) = await dockerUsage(context: place)
        guard let usage = found else { return ([], note, nil) }
        var notes: [String] = []
        if usage.unusedVolumes == nil || usage.untaggedImages == nil || usage.stoppedContainers == nil { notes.append(Self.noDetails) }
        var described: [DockerContainer]?
        if let ids = usage.containerIDs {
            described = await containers(ids, context: place)
            if described == nil { notes.append(Self.noContainers) }
        }
        let env = context.env
        let made = Self.rows(
            for: usage, containers: described, place: place, now: env.now(), staleDays: context.settings.value.staleBuildFolderDays,
            folderExists: { FSScan.exists(URL(fileURLWithPath: $0)) })
        return (made.rows, notes.isEmpty ? nil : notes.joined(separator: Localization.gap), made.kept)
    }

    func dockerRows(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> (rows: [DeveloperRow], note: String?) {
        guard tools.has("docker") else { return ([], nil) }
        progress("docker system df")
        async let here = rows(in: nil)
        let places = await otherPlaces()
        // The other contexts are asked at the same time: each adds up its own disk.
        let there = await withTaskGroup(of: (Int, [DeveloperRow], String?).self) { group -> [([DeveloperRow], String?)] in
            for (index, place) in places.enumerated() {
                group.addTask {
                    let found = await self.rows(in: place)
                    return (index, found.rows, found.kept)
                }
            }
            var found = [([DeveloperRow], String?)](repeating: ([], nil), count: places.count)
            for await (index, rows, kept) in group { found[index] = (rows, kept) }
            return found
        }
        var (rows, note, kept) = await here
        rows += there.flatMap(\.0)
        if note == Self.notRunning, let disks = idleDisks() { note = disks }
        // What is kept is said for every Docker. Another one's trouble is not: it has no rows,
        // and "Docker is not running" would read as if it were about the one in use.
        let notes = [note, kept].compactMap { $0 } + there.compactMap(\.1)
        return (rows, notes.isEmpty ? nil : notes.joined(separator: Localization.gap))
    }

    /// What to say when Docker is not running but its disk is there: the size, and that
    /// Sauber does not start Docker to look inside.
    func idleDisks() -> String? {
        let env = context.env
        let places = [
            ("Docker Desktop", "~/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw"),
            ("OrbStack", "~/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img"),
        ]
        let found = places.compactMap { name, path -> String? in
            let size = FSScan.measure(env.expand(path)).bytes
            return size > 0 ? L("\(name)'s disk takes \(ByteFormat.string(size))") : nil
        }
        guard !found.isEmpty else { return nil }
        let disks = found.joined(separator: ", ")
        return L("Docker is not running. \(disks). Start Docker to see what is inside; Sauber does not start it for you.")
    }

    /// The start of the IDs of the volumes' parts. The rest is the volume's name, and "@" with
    /// the context after it when that is not the current one.
    static let volumePartPrefix = "containers.volumes:"

    /// The rows for what one Docker holds, and a sentence about the stopped containers that
    /// are not offered. `place` is the context when it is not the current one: its name goes
    /// into every command, ID and title.
    static func rows(
        for usage: DockerUsage, containers: [DockerContainer]? = nil, place: String? = nil, now: Date = Date(), staleDays: Int = 30,
        folderExists: (String) -> Bool = { FSScan.exists(URL(fileURLWithPath: $0)) }
    ) -> (rows: [DeveloperRow], kept: String?) {
        var rows: [DeveloperRow] = []
        let at = arguments(for: place)
        let mark = place.map { "@" + $0 } ?? ""
        let named = place.map { " · " + $0 } ?? ""
        func part(_ id: String, _ title: String, _ arguments: [String], bytes: Int64, items: Int = 1, modified: Date? = nil) -> DeveloperPart {
            DeveloperPart(
                id: "containers." + id + mark, title: title, paths: [], method: .command(tool: "docker", arguments: at + arguments),
                bytes: bytes, items: max(items, 1), modified: modified)
        }
        func row(
            _ id: String, _ title: String, _ arguments: [String], detail: String? = nil, bytes: Int64, items: Int, safe: Bool = true,
            holdsData: Bool = false, always: Bool = false, why: String, whatHappens: String
        ) {
            guard bytes > 0 || (always && items > 0) else { return }
            let only = part(id, title + named, arguments, bytes: bytes, items: items)
            rows.append(DeveloperRow(
                id: only.id, title: title + named, detail: detail ?? only.method.commandLine ?? "", parts: [only],
                safe: safe, holdsData: holdsData, why: why, whatHappens: whatHappens))
        }
        func many(
            _ id: String, _ title: String, detail: String, parts: [DeveloperPart], safe: Bool = false, holdsData: Bool = false,
            why: String, whatHappens: String
        ) {
            guard !parts.isEmpty else { return }
            rows.append(DeveloperRow(
                id: "containers." + id + mark, title: title + named, detail: detail,
                evidence: parts.compactMap(\.method.commandLine).joined(separator: "\n"), parts: parts, safe: safe, holdsData: holdsData,
                why: why, whatHappens: whatHappens))
        }

        row("images", L("Unused images"), ["image", "prune", "-f"],
            bytes: usage.untaggedImages?.bytes ?? 0, items: usage.untaggedImages?.count ?? 0,
            why: L("Images without a tag that no container uses. Most are what a newer build of the same image left behind."),
            whatHappens: L("Docker removes the unused images that have no tag. Images with a tag stay."))

        let taggedWhy = L("Images with a tag that no container uses. Docker can pull the ones that came from a registry again. Images you built, loaded or committed on this Mac may not be recoverable, so this is your call.")
        if let images = usage.unusedTaggedImages {
            // One by one, by the names found now: an image that came into use since stays.
            let parts = images.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }.map { image in
                part("image:" + image.id, image.names.count > 1 ? L("\(image.names[0]) and \(image.names.count - 1) more") : image.names[0],
                     ["image", "rm"] + image.names, bytes: image.bytes, modified: image.created)
            }
            many("taggedImages", L("Unused tagged images"), detail: "docker image rm <name>", parts: parts, why: taggedWhy,
                 whatHappens: L("Docker removes exactly the images that were found, by name. One that a container uses by then stays."))
        } else {
            let tagged = usage.unusedTagged
            row("taggedImages", L("Unused tagged images"), ["image", "prune", "-a", "-f"],
                bytes: tagged.bytes, items: tagged.items, safe: false, why: taggedWhy,
                whatHappens: L("Docker removes every image that no container uses, with or without a tag."))
        }

        // Stopped containers, each for the reason it looks left behind. `docker container
        // prune` would also take one that stops between the scan and the clean; `rm` takes
        // the ones found now, by ID, and refuses one that runs again.
        var keptCount = 0
        if let containers {
            func bytes(_ list: [DockerContainer]) -> Int64 { list.reduce(0) { $0 + (usage.containerBytes[$1.id] ?? 0) } }
            func old(_ c: DockerContainer, _ seconds: TimeInterval) -> Bool { c.lastActive.map { now.timeIntervalSince($0) > seconds } ?? false }
            let busyProjects = Set(containers.filter { !$0.isStopped }.compactMap(\.project))
            var never: [DockerContainer] = [], tests: [DockerContainer] = [], long: [DockerContainer] = []
            var orphans: [String: [DockerContainer]] = [:]
            for c in containers where c.isStopped {
                if c.restarts {
                    keptCount += 1
                } else if c.started == nil {
                    if old(c, settle) { never.append(c) } else { keptCount += 1 }
                } else if c.isTest {
                    if old(c, settle) { tests.append(c) } else { keptCount += 1 }
                } else if let project = c.project, let folder = c.projectFolder, folder.hasPrefix("/"), !folderExists(folder),
                          !busyProjects.contains(project) {
                    orphans[project, default: []].append(c)
                } else if old(c, Double(staleDays) * 86_400) {
                    long.append(c)
                } else {
                    keptCount += 1
                }
            }
            // A project counts as gone only when none of its containers is kept for another reason.
            let partly = Set(containers.filter { c in
                c.isStopped && c.project != nil && orphans[c.project!]?.contains(c) != true
            }.compactMap(\.project))
            for project in orphans.keys where partly.contains(project) {
                for c in orphans[project] ?? [] {
                    if old(c, Double(staleDays) * 86_400) { long.append(c) } else { keptCount += 1 }
                }
                orphans[project] = nil
            }

            row("neverStarted", L("Containers that never started"), ["container", "rm"] + never.map(\.id), detail: "docker container rm <id>",
                bytes: bytes(never), items: never.count, always: true,
                why: L("They were created more than a day ago and never started, so nothing was ever written in them."),
                whatHappens: L("Docker removes exactly the containers that were found, by ID. Their images and volumes stay."))
            row("tests", L("Leftover test containers"), ["container", "rm", "-v"] + tests.map(\.id), detail: "docker container rm -v <id>",
                bytes: bytes(tests), items: tests.count, always: true,
                why: L("A test run made them (they carry the Testcontainers label) and did not clean up after itself. They stopped more than a day ago."),
                whatHappens: L("Docker removes exactly the containers that were found, by ID, with the nameless volumes they made. Named volumes and images stay."))

            let gone = orphans.keys.sorted().map { project -> DeveloperPart in
                let list = orphans[project] ?? []
                return part("orphan:" + project, L("Project \(project)"), ["container", "rm"] + list.map(\.id), bytes: bytes(list),
                            items: list.count, modified: list.compactMap(\.lastActive).max())
            }
            let folders = orphans.keys.sorted().compactMap { orphans[$0]?.first?.projectFolder }.joined(separator: ", ")
            many("orphans", gone.count == 1 ? L("Containers of a project that is gone") : L("Containers of projects that are gone"),
                 detail: L("Started from \(folders)"), parts: gone, holdsData: true,
                 why: L("They were started with Docker Compose from a folder that no longer exists, and none of them is running. A stopped container keeps the files that were written inside it."),
                 whatHappens: L("Docker removes exactly the containers that were found, by ID. Files written inside them are deleted too. Their images and volumes stay."))

            // Old ones together by project, the rest one by one.
            var groups: [String: [DockerContainer]] = [:], order: [String] = []
            for c in long.sorted(by: { ($0.lastActive ?? now) < ($1.lastActive ?? now) }) {
                let key = c.project.map { "project:" + $0 } ?? c.id
                if groups[key] == nil { order.append(key) }
                groups[key, default: []].append(c)
            }
            let aged = order.map { key -> DeveloperPart in
                let list = groups[key] ?? []
                let title = list[0].project.map { L("Project \($0)") } ?? list[0].name
                return part("old:" + key, title, ["container", "rm"] + list.map(\.id), bytes: bytes(list), items: list.count,
                            modified: list.compactMap(\.lastActive).max())
            }
            let newest = long.compactMap(\.lastActive).max()
            many("old", L("Containers that stopped long ago"),
                 detail: newest.map { L("Last stopped \(MaintenanceText.ago($0, now: now))") } ?? "docker container rm <id>",
                 parts: aged, holdsData: true,
                 why: L("They stopped more than \(staleDays) days ago and Docker does not start them again by itself. A stopped container keeps the files that were written inside it, and you can start it again."),
                 whatHappens: L("Docker removes exactly the containers that were found, by ID. Files written inside them are deleted too. Their images and volumes stay."))
        }

        row("buildCache", L("Build cache"), ["builder", "prune", "-f"],
            bytes: usage.buildCache.reclaimableBytes, items: usage.buildCache.unused,
            why: L("Layers kept from earlier image builds. The next build makes them again."),
            whatHappens: L("Docker removes the build cache that nothing uses."))

        // `docker volume prune` removes whatever is unused when it runs, and that includes the
        // volumes of containers removed a moment before. So the volumes found now are removed
        // one by one, by name, and Docker refuses any that came into use since.
        let volumes = (usage.unusedVolumes ?? []).filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        many("volumes", L("Unused volumes"), detail: "docker volume rm <name>",
             parts: volumes.map { part("volumes:" + $0.name, L("Volume \(String($0.name.prefix(12)))"), ["volume", "rm", $0.name], bytes: $0.bytes) },
             holdsData: true,
             why: L("Volumes without a name that no container uses. Volumes keep what containers wrote: databases, uploads. Nothing recreates that."),
             whatHappens: L("Docker removes exactly the volumes that were found, by name. One that a container uses again stays."))
        let own = (usage.unusedNamedVolumes ?? []).filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        many("namedVolumes", L("Unused named volumes"), detail: "docker volume rm <name>",
             parts: own.map { volume in
                 part("namedVolumes:" + volume.name, volume.project.map { L("\(volume.name) (project \($0))") } ?? volume.name,
                      ["volume", "rm", volume.name], bytes: volume.bytes)
             },
             holdsData: true,
             why: L("No container uses them, but somebody gave them a name, and they may hold a database. Nothing recreates what is in a volume, so Sauber never selects one for you."),
             whatHappens: L("Docker removes exactly the volumes that were found, by name. One that a container uses again stays."))

        // Two counts, so two pieces of text: how many are kept, and why.
        let kept: String? = keptCount == 0 ? nil
            : (place.map { L("\(keptCount) stopped containers are kept in \($0):") } ?? L("\(keptCount) stopped containers are kept:"))
                + Localization.gap + L("stopped in the last \(staleDays) days, or started again by Docker itself.")
        return (rows, kept)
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
                id: "containers.colima." + profile.name, title: L("Colima profile \(profile.name)"), paths: folders,
                method: .command(tool: "colima", arguments: arguments), bytes: measure.bytes,
                items: max(measure.files, 1), modified: measure.newest))
        }
        guard !parts.isEmpty else { return nil }
        parts.sort { $0.bytes > $1.bytes }
        let commands = parts.compactMap(\.method.commandLine).joined(separator: "; ")
        let used = parts.compactMap(\.modified).max().map { date -> String in
            let ago = MaintenanceText.ago(date, now: env.now())
            return Localization.gap + (parts.count == 1 ? L("Nothing in it changed since \(ago).") : L("Nothing in them changed since \(ago)."))
        } ?? ""
        return DeveloperRow(
            id: "containers.colima", title: parts.count == 1 ? L("Stopped Colima profile") : L("Stopped Colima profiles"),
            detail: commands, parts: parts, holdsData: true,
            why: L("A stopped profile still has its virtual disk, with every image and volume in it.") + used,
            whatHappens: withData
                ? L("Colima deletes each profile together with its disk.")
                : L("Colima deletes each profile."))
    }
}
