import Foundation
import Testing
@testable import SauberCore

@Suite struct ContainerTests {
    /// `docker system df --format json` as Docker 29 prints it.
    static let summary = """
    {"Active":"14","Reclaimable":"7.519GB (39%)","Size":"19.05GB","TotalCount":"70","Type":"Images"}
    {"Active":"10","Reclaimable":"1.657GB (99%)","Size":"1.659GB","TotalCount":"28","Type":"Containers"}
    {"Active":"7","Reclaimable":"1.301GB (6%)","Size":"19.1GB","TotalCount":"29","Type":"Local Volumes"}
    {"Active":"0","Reclaimable":"0B","Size":"0B","TotalCount":"0","Type":"Build Cache"}
    """

    /// `docker system df -v --format json`, cut down to the fields Sauber reads.
    static let details = """
    {"Images":[
       {"ID":"sha256:a1","Repository":"shop","Tag":"3","Containers":"0","Size":"95.3MB","UniqueSize":"20MB"},
       {"ID":"sha256:b2","Repository":"postgres","Tag":"17","Containers":"2","Size":"1GB","UniqueSize":"1GB"},
       {"ID":"sha256:c3","Repository":"<none>","Tag":"<none>","Containers":"0","Size":"900MB","UniqueSize":"12MB"},
       {"ID":"sha256:d4","Repository":"<none>","Tag":"<none>","Containers":"1","Size":"800MB","UniqueSize":"700MB"},
       {"ID":"sha256:a1","Repository":"registry.example/shop","Tag":"<none>","Containers":"0","Size":"95.3MB","UniqueSize":"20MB"}],
     "Containers":[{"ID":"aa11","State":"running","Size":"81.9kB"},{"ID":"bb22","State":"exited","Size":"1.2MB"},{"ID":"cc33","State":"created","Size":"0B"},{"ID":"--force","State":"exited","Size":"0B"},{"State":"exited","Size":"0B"}],
     "Volumes":[
       {"Labels":"com.docker.volume.anonymous=","Links":"0","Name":"4a5d","Size":"300MB"},
       {"Labels":"com.docker.volume.anonymous=","Links":"1","Name":"57b2","Size":"2GB"},
       {"Labels":"com.docker.volume.anonymous=","Links":"0","Name":"--force","Size":"1GB"},
       {"Labels":"com.docker.volume.anonymous=","Links":"N/A","Name":"9c1e","Size":"1GB"},
       {"Labels":"com.docker.volume.anonymous=","Links":"","Name":"77aa","Size":"1GB"},
       {"Labels":"com.docker.volume.anonymous=","Links":null,"Name":"88bb","Size":"1GB"},
       {"Labels":"com.docker.compose.project=shop","Links":"0","Name":"shop_db","Size":"1GB"}],
     "BuildCache":[]}
    """

    /// `docker container inspect aa11 bb22 cc33`, cut down to the fields Sauber reads.
    static let inspected = """
    [{"Id":"aa11","Name":"/web","Created":"2020-03-01T10:00:00.123456789Z","State":{"Status":"running","StartedAt":"2020-03-01T10:00:01.5Z","FinishedAt":"0001-01-01T00:00:00Z","ExitCode":0},
      "HostConfig":{"RestartPolicy":{"Name":"no"}},"Config":{"Labels":{}}},
     {"Id":"bb22","Name":"/importer","Created":"2020-03-01T10:00:00Z","State":{"Status":"exited","StartedAt":"2020-03-01T10:00:01Z","FinishedAt":"2020-03-01T10:05:00.608801966Z","ExitCode":1},
      "HostConfig":{"RestartPolicy":{"Name":"no"}},"Config":{"Labels":null}},
     {"Id":"cc33","Name":"/draft","Created":"2020-03-02T10:00:00Z","State":{"Status":"created","StartedAt":"0001-01-01T00:00:00Z","FinishedAt":"0001-01-01T00:00:00Z","ExitCode":0},
      "HostConfig":{"RestartPolicy":{"Name":""}},"Config":{"Labels":{}}},
     {"Id":"--force","State":{"Status":"exited"}}]
    """

    @Test func dockerSizesAreReadInThousands() {
        #expect(DockerSize.bytes("7.519GB") == 7_519_000_000)
        #expect(DockerSize.bytes("7.519GB (39%)") == 7_519_000_000)
        #expect(DockerSize.bytes("81.9kB") == 81_900)
        #expect(DockerSize.bytes("16.67MB") == 16_670_000)
        #expect(DockerSize.bytes("0B") == 0)
        #expect(DockerSize.bytes("1.2TB") == 1_200_000_000_000)
        #expect(DockerSize.bytes("N/A") == nil)
        #expect(DockerSize.bytes("") == nil)
    }

    @Test func theSummaryIsReadLineByLine() throws {
        let usage = try #require(DockerUsage.parseSummary(Self.summary))
        #expect(usage.images.total == 70)
        #expect(usage.images.unused == 56)
        #expect(usage.images.reclaimableBytes == 7_519_000_000)
        #expect(usage.containers.reclaimableBytes == 1_657_000_000)
        #expect(usage.volumes.reclaimableBytes == 1_301_000_000)
        #expect(usage.buildCache.reclaimableBytes == 0)
        #expect(DockerUsage.parseSummary("Cannot connect to the Docker daemon") == nil)
        #expect(DockerUsage.parseSummary("") == nil)
    }

    @Test func onlyVolumesWithoutNameOrContainerCountAsPrunable() throws {
        var usage = try #require(DockerUsage.parseSummary(Self.summary))
        usage.addDetails(Data(Self.details.utf8))
        #expect(usage.unusedVolumes == [.init(name: "4a5d", bytes: 300_000_000)])
        #expect(usage.stoppedContainers == ["bb22", "cc33"])
        #expect(DockerUsage.isPlainName("shop_db-1.old"))
        for name in ["", "-f", "--force", "a b", "a/b", "../x", "a;b", ".x", String(repeating: "a", count: 256)] {
            #expect(!DockerUsage.isPlainName(name), "\(name)")
        }
    }

    @Test func onlyImagesWithoutAnyTagCountAsUntagged() throws {
        var usage = try #require(DockerUsage.parseSummary(Self.summary))
        #expect(usage.untaggedImages == nil)
        usage.addDetails(Data(Self.details.utf8))
        // Not the one a container uses, nor the one that has a tag under another name. What an
        // image shares with others is not freed.
        #expect(usage.untaggedImages == .init(count: 1, bytes: 12_000_000))
    }

    @Test func onlyWhatDockerMakesAgainIsSelected() throws {
        var usage = try #require(DockerUsage.parseSummary(Self.summary))
        usage.addDetails(Data(Self.details.utf8))
        let rows = ContainerScanner.rows(for: usage).rows
        #expect(rows.map(\.title) == ["Unused images", "Unused tagged images", "Unused volumes", "Unused named volumes"])
        #expect(rows.map(\.detail) == [
            "docker image prune -f", "docker image rm <name>", "docker volume rm <name>", "docker volume rm <name>",
        ])
        // Each image counts what only it holds: what it shares with others stays.
        #expect(rows.map(\.totalBytes) == [12_000_000, 20_000_000, 300_000_000, 1_000_000_000])
        #expect(rows.map(\.holdsData) == [false, false, true, true])
        for scope in SauberSettings.DeveloperScope.allCases {
            #expect(rows.map { $0.defaultSelection(scope: scope) } == [.all, .nothing, .nothing, .nothing])
        }
        #expect(rows[0].parts.first?.method == .command(tool: "docker", arguments: ["image", "prune", "-f"]))
        #expect(rows[0].parts.first?.items == 1)
        #expect(rows[1].why.contains("may not be recoverable"))
        // By name, never "whatever is unused by then".
        #expect(rows[1].parts.map(\.method) == [.command(tool: "docker", arguments: ["image", "rm", "shop:3"])])
        #expect(rows[3].parts.map(\.title) == ["shop_db (project shop)"])
        #expect(rows[3].parts.map(\.method) == [.command(tool: "docker", arguments: ["volume", "rm", "shop_db"])])
        #expect(rows[3].why.contains("may hold a database"))
        // Docker's data is not in a folder Sauber could remove itself.
        #expect(rows.flatMap(\.parts).allSatisfy { $0.paths.isEmpty })
    }

    @Test func anImageGoesWithEveryNameItHas() throws {
        var usage = try #require(DockerUsage.parseSummary(Self.summary))
        usage.addDetails(Data("""
        {"Images":[
          {"ID":"sha256:a1","Repository":"shop","Tag":"3","Containers":"0","Size":"95MB","UniqueSize":"20MB","CreatedAt":"2026-12-25 14:13:55 +0200 IST"},
          {"ID":"sha256:a1","Repository":"registry.example:5000/team/shop","Tag":"<none>","Digest":"sha256:0f0f","Containers":"0","Size":"95MB","UniqueSize":"20MB"},
          {"ID":"sha256:e5","Repository":"-rf","Tag":"1","Containers":"0","Size":"1GB","UniqueSize":"1GB"},
          {"ID":"not an id","Repository":"odd","Tag":"1","Containers":"0","Size":"1GB","UniqueSize":"1GB"}]}
        """.utf8))
        let images = try #require(usage.unusedTaggedImages)
        #expect(images.map(\.names) == [["shop:3", "registry.example:5000/team/shop@sha256:0f0f"]])
        #expect(images[0].created == Date(timeIntervalSince1970: 1_798_200_835))
        let row = try #require(ContainerScanner.rows(for: usage).rows.first { $0.id == "containers.taggedImages" })
        #expect(row.parts.map(\.title) == ["shop:3 and 1 more"])
        #expect(DockerUsage.isImageID("sha256:0a9f") && !DockerUsage.isImageID("sha256:") && !DockerUsage.isImageID("--force"))
    }

    // MARK: - Stopped containers, by the reason they look left behind

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func container(
        _ id: String, _ status: String = "exited", days: Double, started: Bool = true, restart: String = "no", labels: [String: String] = [:]
    ) -> DockerContainer {
        let at = Self.now.addingTimeInterval(-days * 86_400)
        return DockerContainer(
            id: id, name: "name-" + id, status: status, created: at.addingTimeInterval(-60), started: started ? at.addingTimeInterval(-30) : nil,
            finished: started && status != "running" ? at : nil, restart: restart, labels: labels)
    }

    private func compose(_ project: String, _ folder: String) -> [String: String] {
        ["com.docker.compose.project": project, "com.docker.compose.project.working_dir": folder]
    }

    @Test func stoppedContainersAreOfferedForTheReasonTheyLookLeftBehind() throws {
        var usage = try #require(DockerUsage.parseSummary(Self.summary))
        usage.containerBytes = ["never": 0, "test": 4_000, "gone1": 1_000, "gone2": 2_000, "old1": 10_000, "old2": 20_000, "solo": 5_000]
        let containers = [
            container("never", "created", days: 3, started: false),
            container("justmade", "created", days: 0.1, started: false),
            container("test", days: 2, labels: ["org.testcontainers": "true"]),
            container("testnow", days: 0.2, labels: ["org.testcontainers": "true"]),
            container("service", days: 100, restart: "unless-stopped"),
            container("gone1", days: 2, labels: compose("shop", "/Users/you/git/shop")),
            container("gone2", days: 50, labels: compose("shop", "/Users/you/git/shop")),
            container("old1", days: 90, labels: compose("blog", "/Users/you/git/blog")),
            container("old2", days: 120, labels: compose("blog", "/Users/you/git/blog")),
            container("solo", days: 40),
            container("recent", days: 5),
            container("up", "running", days: 200),
        ]
        let made = ContainerScanner.rows(
            for: usage, containers: containers, now: Self.now, staleDays: 30, folderExists: { $0 == "/Users/you/git/blog" })
        let rows = made.rows.filter { !$0.id.contains("mages") && !$0.id.contains("olumes") }
        #expect(rows.map(\.id) == ["containers.neverStarted", "containers.tests", "containers.orphans", "containers.old"])
        #expect(rows.map(\.title) == [
            "Containers that never started", "Leftover test containers", "Containers of a project that is gone", "Containers that stopped long ago",
        ])
        #expect(rows.map { $0.defaultSelection(scope: .staleOnly) } == [.all, .all, .nothing, .nothing])
        #expect(rows.map(\.holdsData) == [false, false, true, true])
        #expect(rows.map(\.totalBytes) == [0, 4_000, 3_000, 35_000])

        func commands(_ row: DeveloperRow) -> [[String]] {
            row.parts.map { if case .command(_, let arguments) = $0.method { arguments } else { [] } }
        }
        #expect(commands(rows[0]) == [["container", "rm", "never"]])
        #expect(commands(rows[1]) == [["container", "rm", "-v", "test"]], "with the nameless volumes it made")
        #expect(commands(rows[2]) == [["container", "rm", "gone1", "gone2"]])
        #expect(rows[2].detail == "Started from /Users/you/git/shop")
        #expect(rows[2].parts.map(\.title) == ["Project shop"])
        // The oldest first; a project's containers go together.
        #expect(commands(rows[3]) == [["container", "rm", "old2", "old1"], ["container", "rm", "solo"]])
        #expect(rows[3].parts.map(\.title) == ["Project blog", "name-solo"])
        #expect(rows[3].detail == "Last stopped 40 days ago")
        #expect(rows[3].why.contains("more than 30 days ago"))
        // Never a prune, and never a running one or one Docker restarts.
        let all = rows.flatMap(commands).flatMap { $0 }
        #expect(!all.contains("prune") && Set(all).isDisjoint(with: ["up", "service", "recent", "justmade", "testnow"]))
        #expect(made.kept == "4 stopped containers are kept: stopped in the last 30 days, or started again by Docker itself.")
    }

    @Test func aProjectWithSomethingRunningOrKeptIsNotGone() throws {
        let usage = try #require(DockerUsage.parseSummary(Self.summary))
        let gone = compose("shop", "/Users/you/git/shop")
        // One of its containers still runs.
        var made = ContainerScanner.rows(
            for: usage, containers: [container("a", days: 50, labels: gone), container("b", "running", days: 1, labels: gone)],
            now: Self.now, folderExists: { _ in false })
        #expect(made.rows.map(\.id).filter { $0.contains("orphans") }.isEmpty)
        #expect(made.rows.contains { $0.id == "containers.old" })
        // One of them is restarted by Docker: the others are judged by their age alone.
        made = ContainerScanner.rows(
            for: usage, containers: [container("a", days: 2, labels: gone), container("b", days: 2, restart: "always", labels: gone)],
            now: Self.now, folderExists: { _ in false })
        #expect(made.rows.filter { $0.id.hasPrefix("containers.o") }.isEmpty)
        #expect(made.kept?.hasPrefix("2 stopped containers are kept") == true)
        // Without the one-by-one description nothing is offered at all.
        #expect(ContainerScanner.rows(for: usage, containers: nil).rows.allSatisfy { !$0.title.contains("ontainers") })
    }

    @Test func whatDockerSaysOfAContainerIsRead() throws {
        let containers = try #require(DockerContainer.parse(Data(Self.inspected.utf8)))
        #expect(containers.map(\.id) == ["aa11", "bb22", "cc33"], "an ID that could be taken for an option is dropped")
        #expect(containers.map(\.name) == ["web", "importer", "draft"])
        #expect(containers.map(\.isStopped) == [false, true, true])
        #expect(containers.map { $0.started == nil } == [false, false, true])
        #expect(containers[1].finished == Date(timeIntervalSince1970: 1_583_057_100) && containers[1].exitCode == 1)
        #expect(containers[0].finished == nil && containers[2].restarts == false)
        #expect(DockerContainer.parse(Data("Cannot connect".utf8)) == nil)
        #expect(DockerDate.inspected("2026-12-21T11:50:38.608801966+02:00") == Date(timeIntervalSince1970: 1_797_846_638))
        #expect(DockerUsage.labels("com.docker.compose.project=shop,com.docker.volume.anonymous=") == [
            "com.docker.compose.project": "shop", "com.docker.volume.anonymous": "",
        ])
    }

    // MARK: - More than one Docker

    @Test func anotherContextHasItsNameInEveryCommand() throws {
        var usage = try #require(DockerUsage.parseSummary(Self.summary))
        usage.addDetails(Data(Self.details.utf8))
        let rows = ContainerScanner.rows(
            for: usage, containers: [container("never", "created", days: 3, started: false)], place: "colima-two", now: Self.now).rows
        #expect(rows.map(\.id) == [
            "containers.images@colima-two", "containers.taggedImages@colima-two", "containers.neverStarted@colima-two",
            "containers.volumes@colima-two", "containers.namedVolumes@colima-two",
        ])
        #expect(rows.allSatisfy { $0.title.hasSuffix(" · colima-two") })
        for part in rows.flatMap(\.parts) {
            guard case .command("docker", let arguments) = part.method else { Issue.record("not docker"); continue }
            #expect(arguments.prefix(2) == ["--context", "colima-two"], "\(arguments)")
            #expect(ContainerScanner.place(of: part) == "colima-two" && part.id.hasSuffix("@colima-two"))
        }
        #expect(DeveloperCleaner.remaining("containers.volumes:4a5d@colima-two", in: usage).bytes == 300_000_000)
        #expect(DeveloperCleaner.remaining("containers.namedVolumes:shop_db@colima-two", in: usage).bytes == 1_000_000_000)
        #expect(DeveloperCleaner.remaining("containers.image:sha256:a1", in: usage).bytes == 20_000_000)
        #expect(DeveloperCleaner.remaining("containers.old:bb22", in: usage) == (0, 0))
    }

    @Test func everyDockerOnThisMacIsReadOnce() async throws {
        let fx = try DeveloperFixture()
        let summary = fx.base.appendingPathComponent("df.json"), details = fx.base.appendingPathComponent("dfv.json")
        let inspected = fx.base.appendingPathComponent("inspect.json")
        try Data(Self.summary.utf8).write(to: summary)
        try Data(Self.details.utf8).write(to: details)
        try Data(Self.inspected.utf8).write(to: inspected)
        // Stand-ins for sockets: "default" leads to the current one's, "old" has none any more.
        let one = fx.base.appendingPathComponent("one.sock"), two = fx.base.appendingPathComponent("two.sock")
        let same = fx.base.appendingPathComponent("same.sock"), recent = fx.base.appendingPathComponent("recent.json")
        try Data().write(to: one)
        try Data().write(to: two)
        try FileManager.default.createSymbolicLink(at: same, withDestinationURL: one)
        try fx.tool("docker", """
        echo "$*" >> "$LOG"
        if [ "$1" = '--context' ]; then
          if [ "$2" != 'two' ]; then exit 1; fi
          shift 2
        fi
        case "$*" in
          'context ls --format json')
            echo '{"Current":true,"DockerEndpoint":"unix://\(one.path)","Name":"one"}'
            echo '{"Current":false,"DockerEndpoint":"unix://\(two.path)","Name":"two"}'
            echo '{"Current":false,"DockerEndpoint":"unix://\(same.path)","Name":"default"}'
            echo '{"Current":false,"DockerEndpoint":"unix://\(fx.base.path)/gone.sock","Name":"old"}'
            echo '{"Current":false,"DockerEndpoint":"ssh://deploy@server","Name":"server"}'
            echo '{"Current":false,"DockerEndpoint":"unix://\(two.path)","Name":"--force"}'
            exit 0;;
          'context inspect'*) echo 'unix://\(one.path)'; exit 0;;
          'system df --format json') cat '\(summary.path)'; exit 0;;
          'system df -v --format json') cat '\(details.path)'; exit 0;;
          'container inspect aa11 bb22 cc33') if [ -e '\(recent.path)' ]; then cat '\(recent.path)'; else cat '\(inspected.path)'; fi; exit 0;;
        esac
        exit 64
        """)
        let group = await ContainerScanner(context: fx.context()).scan(progress: { _ in })
        let here = ["images", "taggedImages", "neverStarted", "old", "volumes", "namedVolumes"].map { "containers." + $0 }
        #expect(group.rows.map(\.id) == here + here.map { $0 + "@two" })
        #expect(group.note == nil)

        // What is kept is said for each Docker, with the other one's name.
        try Data(Self.inspected.replacingOccurrences(of: "2020-03-01T10:05:00.608801966Z", with: "2999-01-01T00:00:00Z").utf8).write(to: recent)
        let again = await ContainerScanner(context: fx.context()).scan(progress: { _ in })
        #expect(again.rows.map(\.id) == (here + here.map { $0 + "@two" }).filter { !$0.contains(".old") })
        #expect(again.note == "1 stopped container is kept: stopped in the last 30 days, or started again by Docker itself. "
            + "1 stopped container is kept in two: stopped in the last 30 days, or started again by Docker itself.")
        let calls = fx.calls("docker")
        #expect(calls.filter { $0.hasPrefix("--context") }.allSatisfy { $0.hasPrefix("--context two ") })
        #expect(calls.contains("--context two container inspect aa11 bb22 cc33"))
        #expect(calls.contains("context inspect two --format {{.Endpoints.docker.Host}}"))
        // Only questions were asked.
        #expect(!calls.contains { $0.contains(" rm") || $0.contains("prune") || $0.contains("start") })
    }

    @Test func aDockerThatIsNotRunningIsNotStartedAndItsDiskIsNamed() async throws {
        let fx = try DeveloperFixture()
        try fx.file("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", bytes: 2_000_000)
        try fx.tool("docker", """
        echo "$*" >> "$LOG"
        if [ "$1 $2" = 'context inspect' ]; then echo 'unix:///var/run/docker.sock'; exit 0; fi
        echo 'Cannot connect to the Docker daemon' >&2; exit 1
        """)
        let group = await ContainerScanner(context: fx.context()).scan(progress: { _ in })
        #expect(group.rows.isEmpty)
        let note = try #require(group.note)
        #expect(note.hasPrefix("Docker is not running. Docker Desktop's disk takes 2") && note.hasSuffix("Sauber does not start it for you."), "\(note)")
    }

    @Test func withoutTheDetailsNothingThatHoldsDataIsOffered() throws {
        let usage = try #require(DockerUsage.parseSummary(Self.summary))
        let rows = ContainerScanner.rows(for: usage).rows
        #expect(rows.map(\.id) == ["containers.taggedImages"])
        #expect(rows[0].detail == "docker image prune -a -f")
        #expect(rows.allSatisfy { $0.defaultSelection(scope: .everything) == DeveloperSelection.nothing })
    }

    @Test func theBuildCacheIsSelected() throws {
        let usage = try #require(DockerUsage.parseSummary(
            #"{"Active":"0","Reclaimable":"2GB","Size":"2GB","TotalCount":"12","Type":"Build Cache"}"#))
        let row = try #require(ContainerScanner.rows(for: usage).rows.first)
        #expect(row.detail == "docker builder prune -f")
        #expect(row.defaultSelection(scope: .staleOnly) == .all)
    }

    @Test func aDaemonThatIsNotRunningGivesANoteAndNothingToClean() async throws {
        let fx = try DeveloperFixture()
        try fx.tool("docker", """
        if [ "$1" = context ]; then echo 'unix:///var/run/docker.sock'; exit 0; fi
        echo 'Cannot connect to the Docker daemon at unix:///var/run/docker.sock.' >&2
        exit 1
        """)
        let group = await ContainerScanner(context: fx.context()).scan(progress: { _ in })
        #expect(group.rows.isEmpty)
        #expect(group.note == ContainerScanner.notRunning)
    }

    @Test func withoutDockerThereIsNoContainersArea() async throws {
        let fx = try DeveloperFixture()
        let group = await ContainerScanner(context: fx.context()).scan(progress: { _ in })
        #expect(group.isEmpty)
        let report = await DeveloperScanner(context: fx.context()).scan()
        #expect(report.group(.containers) == nil)
        #expect(report.totals == .zero)
        #expect(report.headline == DeveloperReport.emptyHeadline)
    }

    @Test func dockerIsOnlyAsked() async throws {
        let fx = try DeveloperFixture()
        let summary = fx.base.appendingPathComponent("df.json"), details = fx.base.appendingPathComponent("dfv.json")
        try Data(Self.summary.utf8).write(to: summary)
        try Data(Self.details.utf8).write(to: details)
        try fx.tool("docker", """
        echo "$*" >> "$LOG"
        if [ "$1 $2" = 'context inspect' ]; then echo 'unix:///Users/you/.colima/default/docker.sock'; exit 0; fi
        if [ "$*" = 'system df --format json' ]; then cat '\(summary.path)'; exit 0; fi
        if [ "$*" = 'system df -v --format json' ]; then cat '\(details.path)'; exit 0; fi
        exit 64
        """)
        let group = await ContainerScanner(context: fx.context()).scan(progress: { _ in })
        // This Docker does not describe its containers, so none is offered, and the note says so.
        #expect(group.note == ContainerScanner.noContainers)
        #expect(group.rows.map(\.id) == [
            "containers.images", "containers.taggedImages", "containers.volumes", "containers.namedVolumes",
        ])
        #expect(fx.calls("docker").sorted() == [
            "container inspect aa11 bb22 cc33", "context inspect --format {{.Endpoints.docker.Host}}", "context ls --format json",
            "system df --format json", "system df -v --format json",
        ])
    }

    @Test func colimaProfilesAreReadAndOnlyPlainNamesPass() {
        let text = """
        {"name":"default","status":"Running","arch":"aarch64","cpus":2,"memory":2147483648,"disk":107374182400,"runtime":"docker"}
        {"name":"build","status":"Stopped","arch":"aarch64","cpus":8,"memory":12884901888,"disk":21474836480,"runtime":"docker"}
        not json
        """
        let profiles = ColimaProfile.parse(text)
        #expect(profiles == [ColimaProfile(name: "default", status: "Running"), ColimaProfile(name: "build", status: "Stopped")])
        #expect(profiles.map(\.isStopped) == [false, true])
        #expect(profiles.map(\.instance) == ["colima", "colima-build"])
        #expect(ColimaProfile(name: "nimerpam-e2e", status: "Stopped").hasPlainName)
        #expect(!ColimaProfile(name: "-f", status: "Stopped").hasPlainName)
        #expect(!ColimaProfile(name: "a/b", status: "Stopped").hasPlainName)
        #expect(!ColimaProfile(name: "a b", status: "Stopped").hasPlainName)
        #expect(!ColimaProfile(name: "", status: "Stopped").hasPlainName)
    }

    @Test func stoppedColimaProfilesHoldDataAndAreNotSelected() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".colima/_lima/colima-build/diffdisk", bytes: 40_000)
        try fx.file(".colima/_lima/_disks/colima-build/datadisk", bytes: 80_000)
        try fx.file(".colima/build/colima.yaml", bytes: 2_000)
        try fx.file(".colima/_lima/colima/diffdisk", bytes: 40_000)
        try fx.file(".colima/_lima/_disks/colima/datadisk", bytes: 80_000)
        try fx.tool("colima", """
        echo "$*" >> "$LOG"
        if [ "$*" = 'list -j' ]; then
          echo '{"name":"default","status":"Running"}'
          echo '{"name":"build","status":"Stopped"}'
          exit 0
        fi
        if [ "$*" = 'delete --help' ]; then echo '  -d, --data    delete container runtime data'; exit 0; fi
        exit 64
        """)
        let row = try #require(await ContainerScanner(context: fx.context()).colimaRow())
        #expect(row.title == "Stopped Colima profile")
        #expect(row.detail == "colima delete build --data -f")
        #expect(row.holdsData)
        #expect(row.defaultSelection(scope: .everything) == DeveloperSelection.nothing)
        let part = try #require(row.parts.first)
        #expect(row.parts.count == 1)
        #expect(part.method == .command(tool: "colima", arguments: ["delete", "build", "--data", "-f"]))
        #expect(Set(part.paths.map { fx.context().env.display($0) })
            == ["~/.colima/_lima/colima-build", "~/.colima/_lima/_disks/colima-build", "~/.colima/build"])
        #expect(part.bytes >= 120_000)
        // The running profile is not touched, and nothing was deleted to find this out.
        #expect(fx.calls("colima") == ["list -j", "delete --help"])
    }

    @Test func anOlderColimaIsNotToldAboutTheDataDisk() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".colima/_lima/colima-e2e/diffdisk", bytes: 40_000)
        try fx.file(".colima/_lima/_disks/colima-e2e/datadisk", bytes: 80_000)
        try fx.tool("colima", """
        if [ "$*" = 'list -j' ]; then echo '{"name":"e2e","status":"Stopped"}'; exit 0; fi
        if [ "$*" = 'delete --help' ]; then echo '  -f, --force   do not prompt for yes/no'; exit 0; fi
        exit 64
        """)
        let row = try #require(await ContainerScanner(context: fx.context()).colimaRow())
        #expect(row.detail == "colima delete e2e -f")
        // The disk it would leave behind is not counted as freed.
        #expect(row.parts.first?.paths.map(\.lastPathComponent) == ["colima-e2e"])
        #expect((row.parts.first?.bytes ?? 0) < 80_000)
    }

    @Test func dockerOnAnotherComputerIsNeverTouched() async throws {
        #expect(ContainerScanner.isOnThisMac("unix:///var/run/docker.sock"))
        #expect(ContainerScanner.isOnThisMac("tcp://127.0.0.1:2375"))
        #expect(!ContainerScanner.isOnThisMac("ssh://deploy@server"))
        #expect(!ContainerScanner.isOnThisMac("tcp://10.0.0.4:2376"))
        #expect(!ContainerScanner.isOnThisMac("tcp://localhost.example.com:2376"))
        #expect(!ContainerScanner.isOnThisMac(""))

        let fx = try DeveloperFixture()
        try fx.tool("docker", """
        echo "$*" >> "$LOG"
        if [ "$1 $2" = 'context inspect' ]; then echo 'ssh://deploy@server'; exit 0; fi
        echo '{"Active":"0","Reclaimable":"5GB","Size":"5GB","TotalCount":"9","Type":"Images"}'
        """)
        let context = fx.context()
        let group = await ContainerScanner(context: context).scan(progress: { _ in })
        #expect(group.rows.isEmpty)
        #expect(group.note == ContainerScanner.elsewhere)

        // Connected to the server after the scan: the prune is not run.
        var usage = try #require(DockerUsage.parseSummary(Self.summary))
        usage.addDetails(Data(Self.details.utf8))
        let report = DeveloperReport(
            groups: [DeveloperGroup(id: .containers, rows: ContainerScanner.rows(for: usage).rows)], scope: .staleOnly)
        let summary = await DeveloperCleaner(context: context).clean(
            report, selection: ["containers.taggedImages": .all, "containers.volumes": .all])
        #expect(summary.freedBytes == 0)
        #expect(summary.outcomes.count == 2)
        #expect(summary.outcomes.allSatisfy { $0.skipped == ContainerScanner.elsewhere })
        #expect(!fx.calls("docker").contains { $0.contains("prune") || $0.contains(" rm ") })
    }

    @Test func aProfileThatWasStartedSinceTheScanIsNotDeleted() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".colima/_lima/colima-build/diffdisk", bytes: 40_000)
        let started = fx.base.appendingPathComponent("started")
        try fx.tool("colima", """
        echo "$*" >> "$LOG"
        if [ "$*" = 'list -j' ]; then
          if [ -e '\(started.path)' ]; then echo '{"name":"build","status":"Running"}'
          else echo '{"name":"build","status":"Stopped"}'; fi
        fi
        """)
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        #expect(report.row("containers.colima") != nil)
        try Data().write(to: started)
        let summary = await DeveloperCleaner(context: context).clean(report, selection: ["containers.colima": .all])
        #expect(summary.outcomes.first?.skipped == "it is running")
        #expect(!fx.calls("colima").contains { $0.hasPrefix("delete build") })
        #expect(fx.exists(".colima/_lima/colima-build/diffdisk"))
    }
}
