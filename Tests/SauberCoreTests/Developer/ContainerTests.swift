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
        let rows = ContainerScanner.rows(for: usage)
        #expect(rows.map(\.title) == ["Unused images", "Unused tagged images", "Stopped containers", "Unused volumes"])
        #expect(rows.map(\.detail) == [
            "docker image prune -f", "docker image prune -a -f", "docker container rm <id>", "docker volume rm <name>",
        ])
        // The untagged images are counted once, in their own row.
        #expect(rows.map(\.totalBytes) == [12_000_000, 7_519_000_000 - 12_000_000, 1_657_000_000, 300_000_000])
        #expect(rows.map(\.holdsData) == [false, false, true, true])
        for scope in SauberSettings.DeveloperScope.allCases {
            #expect(rows.map { $0.defaultSelection(scope: scope) } == [.all, .nothing, .nothing, .nothing])
        }
        #expect(rows[0].parts.first?.method == .command(tool: "docker", arguments: ["image", "prune", "-f"]))
        #expect(rows[0].parts.first?.items == 1)
        #expect(rows[1].why.contains("may not be recoverable"))
        #expect(rows[2].whatHappens.contains("Files written inside them are deleted too"))
        // Docker's data is not in a folder Sauber could remove itself.
        #expect(rows.flatMap(\.parts).allSatisfy { $0.paths.isEmpty })
    }

    @Test func removingEveryUnusedImageTakesTheUntaggedOnesOutOfTheReportToo() throws {
        var usage = try #require(DockerUsage.parseSummary(Self.summary))
        usage.addDetails(Data(Self.details.utf8))
        let report = DeveloperReport(
            groups: [DeveloperGroup(id: .containers, rows: ContainerScanner.rows(for: usage))], scope: .staleOnly)
        #expect(report.removing(partIDs: ["containers.taggedImages"]).rows.map(\.id) == ["containers.stopped", "containers.volumes"])
        #expect(report.removing(partIDs: ["containers.images"]).row("containers.taggedImages") != nil)
    }

    @Test func withoutTheDetailsNothingThatHoldsDataIsOffered() throws {
        let usage = try #require(DockerUsage.parseSummary(Self.summary))
        let rows = ContainerScanner.rows(for: usage)
        #expect(rows.map(\.id) == ["containers.taggedImages"])
        #expect(rows.allSatisfy { $0.defaultSelection(scope: .everything) == DeveloperSelection.nothing })
    }

    @Test func theBuildCacheIsSelected() throws {
        let usage = try #require(DockerUsage.parseSummary(
            #"{"Active":"0","Reclaimable":"2GB","Size":"2GB","TotalCount":"12","Type":"Build Cache"}"#))
        let row = try #require(ContainerScanner.rows(for: usage).first)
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
        #expect(group.note == nil)
        #expect(group.rows.map(\.id) == [
            "containers.images", "containers.taggedImages", "containers.stopped", "containers.volumes",
        ])
        #expect(fx.calls("docker") == [
            "context inspect --format {{.Endpoints.docker.Host}}", "system df --format json", "system df -v --format json",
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
            groups: [DeveloperGroup(id: .containers, rows: ContainerScanner.rows(for: usage))], scope: .staleOnly)
        let summary = await DeveloperCleaner(context: context).clean(
            report, selection: ["containers.taggedImages": .all, "containers.stopped": .all])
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
