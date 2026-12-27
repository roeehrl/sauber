import Foundation
import Testing
@testable import SauberCore

/// Virtual machines on a made-up Mac: a home folder, an external drive and stand-in tools.
/// Nothing here asks a real tool or touches a real machine.
@Suite struct VirtualMachineTests {
    static let lumeSettings = """
    # Lume Configuration

    defaultLocationName: "external"
    cacheDirectory: "~/.lume/cache"

    # VM Locations
    vmLocations:
      - name: "home"
        path: "~/.lume"
      - name: "external"
        path: "/Volumes/VMStorage/lume"

    # Registry Configuration
    registry:
      type: "ghcr"
    """

    static func lumeEntry(_ name: String, _ status: String, in place: String, allocated: Int = 5_000_000) -> String {
        """
        {"name": "\(name)", "status": "\(status)", "locationName": "\(place)", "os": "macOS",
         "diskSize": {"total": 90000000, "allocated": \(allocated)}}
        """
    }

    /// Lume with one machine in the home folder and three on an external drive, one of
    /// them running. `lume delete` removes the machine's folder, as the real one does.
    static func lumeFixture(runningStatus: String = "running") throws -> DeveloperFixture {
        let fx = try DeveloperFixture()
        try fx.file(".config/lume/config.yaml", text: lumeSettings)
        for file in ["config.json", "disk.img", "nvram.bin"] {
            try fx.file(".lume/local/\(file)", bytes: 40_000)
            for name in ["alpha", "beta", "busy"] {
                try fx.systemFile("/Volumes/VMStorage/lume/\(name)/\(file)", bytes: 60_000)
            }
        }
        let listing = fx.base.appendingPathComponent("lume.json")
        let entries = [
            lumeEntry("local", "stopped", in: "home"), lumeEntry("alpha", "stopped", in: "external"),
            lumeEntry("beta", "stopped", in: "external"), lumeEntry("busy", runningStatus, in: "external"),
        ]
        try Data("[\(entries.joined(separator: ","))]".utf8).write(to: listing)
        try fx.tool("lume", """
        echo "$*" >> "$LOG"
        if [ "$1 $2 $3" = 'ls --format json' ]; then cat '\(listing.path)'; exit 0; fi
        if [ "$1 $3" = 'delete --storage' ]; then
          if [ "$4" = 'home' ]; then rm -rf '\(fx.url(".lume").path)'/"$2"; else rm -rf '\(fx.systemURL("/Volumes/VMStorage/lume").path)'/"$2"; fi
          exit 0
        fi
        exit 64
        """)
        return fx
    }

    // MARK: - Reading what tools say

    @Test func lumeStoragePlacesAreReadFromItsSettings() {
        let places = VirtualMachineScanner.lumeLocations(in: Self.lumeSettings)
        #expect(places.map(\.name) == ["home", "external"])
        #expect(places.map(\.path) == ["~/.lume", "/Volumes/VMStorage/lume"])
        #expect(VirtualMachineScanner.lumeLocations(in: "registry:\n  type: ghcr\n").isEmpty)
    }

    @Test func aListWithABannerBeforeItIsStillRead() throws {
        let machines = try #require(VirtualMachineScanner.parseLume("lume v0.6.1\n[\(Self.lumeEntry("a", "stopped", in: "home"))]"))
        #expect(machines.count == 1 && machines[0].name == "a" && machines[0].allocated == 5_000_000)
        #expect(VirtualMachineScanner.parseLume("not json") == nil)
    }

    @Test func limaAndTartListsAreRead() throws {
        let lima = VirtualMachineScanner.parseLima("""
        {"name":"default","status":"Running","dir":"/Users/you/.lima/default"}
        {"name":"old","status":"Stopped","dir":"/Users/you/.lima/old"}
        garbage
        """)
        #expect(lima.map(\.name) == ["default", "old"] && lima.map(\.status) == ["Running", "Stopped"])
        let tart = try #require(VirtualMachineScanner.parseTart("""
        [{"Name":"sequoia","State":"stopped","Source":"local"},{"Name":"ghcr.io/x/y:latest","State":"stopped","Source":"OCI"}]
        """))
        // What Tart pulled from a registry is a cache, not a machine somebody made.
        #expect(tart.map(\.name) == ["sequoia"])
    }

    // MARK: - Lume

    @Test func lumeMachinesAreListedByDiskAndTheRunningOneIsLeftOut() async throws {
        let fx = try Self.lumeFixture()
        let group = await VirtualMachineScanner(context: fx.contextWithDrives()).scan()
        #expect(group.rows.map(\.id) == ["vm.lume", "vm.lume@VMStorage"])
        #expect(group.note == "1 running machine is not listed.")

        let home = try #require(group.rows.first)
        // Found by Lume and by its folder under the home folder: one machine, removed by Lume.
        #expect(home.parts.map(\.title) == ["local"])
        #expect(home.parts[0].method == .command(tool: "lume", arguments: ["delete", "local", "--storage", "home", "--force"]))
        #expect(home.parts[0].volume == nil)
        #expect(home.detail == "0 of 1 machine not started in 60 days")

        let drive = try #require(group.rows.last)
        #expect(drive.title == "Lume virtual machines")
        #expect(drive.parts.map(\.title).sorted() == ["alpha", "beta"])
        #expect(drive.parts.allSatisfy { $0.volume == "VMStorage" && $0.bytes >= 180_000 })
        #expect(drive.detail == "0 of 2 machines not started in 60 days · on VMStorage")
        #expect(drive.whatHappens.contains("frees space on VMStorage"))
        #expect(drive.evidence == "lume delete <name> --storage <place> --force")
        for part in drive.parts {
            #expect(part.method == .command(tool: "lume", arguments: ["delete", part.title, "--storage", "external", "--force"]))
        }
        for row in group.rows {
            #expect(row.holdsData && !row.safe)
            #expect(row.defaultSelection(scope: .everything) == .nothing)
        }
        // Only the list was asked for.
        #expect(fx.calls("lume") == ["ls --format json"])
    }

    @Test func aMachineThatIsNeitherRunningNorStoppedCountsAsRunning() async throws {
        let fx = try Self.lumeFixture(runningStatus: "provisioning")
        let group = await VirtualMachineScanner(context: fx.contextWithDrives()).scan()
        #expect(!group.rows.flatMap(\.parts).contains { $0.title == "busy" })
        #expect(group.note == "1 running machine is not listed.")
    }

    @Test func whatIsOnAnotherDiskIsLeftOutOfTheFiguresForTheStartupDisk() async throws {
        let fx = try Self.lumeFixture()
        let context = fx.contextWithDrives()
        let report = await DeveloperScanner(context: context).scan()
        let home = try #require(report.row("vm.lume")), drive = try #require(report.row("vm.lume@VMStorage"))
        // The row shows its own size; the section's figures are those of the startup disk.
        #expect(drive.totalBytes >= 360_000 && drive.startupBytes == 0)
        #expect(report.totals.foundBytes == home.totalBytes)
        #expect(report.otherDiskBytes == drive.totalBytes)
        #expect(report.totals.safeBytes == 0 && report.totals.reviewBytes == home.totalBytes)

        let all: [String: DeveloperSelection] = ["vm.lume": .all, "vm.lume@VMStorage": .all]
        #expect(report.selectedBytes(all) == home.totalBytes + drive.totalBytes)
        #expect(report.selectedStartupBytes(all) == home.totalBytes)
        // A report with nothing but machines on a drive still says something was found.
        let onlyDrive = report.removing(partIDs: Set(home.parts.map(\.id)))
        #expect(onlyDrive.totals.foundBytes == 0 && onlyDrive.headline == DeveloperReport.foundHeadline)
    }

    @Test func aMachineOnAnotherDiskIsOnlyEverRemovedByItsTool() async throws {
        let fx = try Self.lumeFixture()
        // Lume is gone: what is on the drive is nobody's to offer, and the folder in the
        // home folder is a machine like any other, for the Trash.
        try FileManager.default.removeItem(at: fx.tools.appendingPathComponent("lume"))
        let group = await VirtualMachineScanner(context: fx.contextWithDrives()).scan()
        #expect(group.rows.map(\.id) == ["vm.other"])
        #expect(group.rows[0].parts.map(\.method) == [.trash])
        #expect(group.rows.flatMap(\.parts).allSatisfy { $0.volume == nil })

        // And the engine refuses a path there, whoever asks.
        let outside = CleanRequest(
            id: "x", section: .developer, title: "x", paths: [fx.systemURL("/Volumes/VMStorage/lume/alpha")],
            method: .trash, removesMachineFiles: true)
        let summary = await fx.contextWithDrives().engine.run([outside])
        #expect(summary.freedBytes == 0 && summary.outcomes[0].failures.count == 1)
        #expect(FSScan.exists(fx.systemURL("/Volumes/VMStorage/lume/alpha/disk.img")))
    }

    @Test func namesThatCouldBeOptionsOrPathsNeverBecomeArguments() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".config/lume/config.yaml", text: Self.lumeSettings)
        let names = ["--force", "two words", "a/b", "..", "-x", "fine"]
        for name in names where !name.contains("/") && name != ".." {
            for file in ["disk.img", "nvram.bin"] { try fx.systemFile("/Volumes/VMStorage/lume/\(name)/\(file)") }
        }
        let listing = fx.base.appendingPathComponent("lume.json")
        try Data("[\(names.map { Self.lumeEntry($0, "stopped", in: "external") }.joined(separator: ","))]".utf8).write(to: listing)
        try fx.tool("lume", "echo \"$*\" >> \"$LOG\"\ncat '\(listing.path)'")
        let group = await VirtualMachineScanner(context: fx.contextWithDrives()).scan()
        #expect(group.rows.flatMap(\.parts).map(\.title) == ["fine"])

        #expect(CleanEngine.isAllowedMachineCommand("lume", ["delete", "fine", "--storage", "external", "--force"]))
        #expect(CleanEngine.isAllowedMachineCommand("limactl", ["delete", "dev"]))
        #expect(CleanEngine.isAllowedMachineCommand("tart", ["delete", "sequoia-14.5"]))
        for arguments in [
            ["delete", "--force", "--storage", "external", "--force"], ["delete", "a b", "--storage", "external", "--force"],
            ["delete", "a", "--storage", "/Volumes/x", "--force"], ["delete", "a", "--storage", "external"],
            ["delete", "a", "b", "--storage", "external", "--force"], ["run", "a", "--storage", "external", "--force"],
            ["delete", "../a", "--storage", "external", "--force"],
        ] {
            #expect(!CleanEngine.isAllowedMachineCommand("lume", arguments), "\(arguments)")
        }
        for arguments in [["delete", "-f"], ["delete", "a", "-f"], ["delete"], ["stop", "a"], ["delete", "a/b"], ["factory-reset", "a"]] {
            #expect(!CleanEngine.isAllowedMachineCommand("limactl", arguments), "\(arguments)")
            #expect(!CleanEngine.isAllowedMachineCommand("tart", arguments), "\(arguments)")
        }

        // The engine checks the shape itself, whatever a row says.
        let request = CleanRequest(
            id: "x", section: .developer, title: "x", paths: [],
            method: .command(tool: "lume", arguments: ["delete", "--force", "--storage", "external", "--force"]))
        let summary = await fx.contextWithDrives().engine.run([request])
        #expect(summary.outcomes[0].skipped == "Sauber does not run that lume command")
        #expect(fx.calls("lume") == ["ls --format json"])
    }

    @Test func aToolThatDoesNotAnswerOffersNothingOfItsOwn() async throws {
        let fx = try Self.lumeFixture()
        try fx.tool("lume", "exit 1")
        let group = await VirtualMachineScanner(context: fx.contextWithDrives()).scan()
        // Not even the folder under the home folder: nobody could say whether it is running.
        #expect(group.rows.isEmpty)
        #expect(group.note == "Lume did not list its machines, so none of them is offered.")
    }

    // MARK: - Lima and Tart

    @Test func limaAndTartMachinesAreRemovedByTheirOwnCommands() async throws {
        let fx = try DeveloperFixture()
        for name in ["dev", "busy"] { try fx.file(".lima/\(name)/diffdisk", bytes: 50_000) }
        try fx.file(".colima/_lima/colima/diffdisk", bytes: 50_000)
        for file in ["config.json", "disk.img", "nvram.bin"] { try fx.file(".tart/vms/sequoia/\(file)", bytes: 30_000) }
        try fx.tool("limactl", """
        echo "$*" >> "$LOG"
        echo '{"name":"dev","status":"Stopped","dir":"\(fx.url(".lima/dev").path)"}'
        echo '{"name":"busy","status":"Running","dir":"\(fx.url(".lima/busy").path)"}'
        echo '{"name":"colima","status":"Stopped","dir":"\(fx.url(".colima/_lima/colima").path)"}'
        """)
        try fx.tool("tart", """
        echo "$*" >> "$LOG"
        echo '[{"Name":"sequoia","State":"stopped","Source":"local"},{"Name":"ghcr.io/a/b:1","State":"stopped","Source":"OCI"}]'
        """)
        let group = await VirtualMachineScanner(context: fx.context()).scan()
        #expect(group.rows.map(\.id) == ["vm.lima", "vm.tart"])
        #expect(group.rows.map(\.title) == ["Lima machines", "Tart virtual machines"])
        // Colima's own machine belongs to the Containers rows, and the running one to nobody.
        #expect(group.rows[0].parts.map(\.method) == [.command(tool: "limactl", arguments: ["delete", "dev"])])
        #expect(group.rows[1].parts.map(\.method) == [.command(tool: "tart", arguments: ["delete", "sequoia"])])
        #expect(group.rows[1].parts[0].paths == [fx.url(".tart/vms/sequoia")])
        #expect(group.note == "1 running machine is not listed.")
        #expect(fx.calls("limactl") == ["list --json"] && fx.calls("tart") == ["list --format json"])
    }

    // MARK: - Found on disk

    /// Machines of five apps, one loose disk, and things that only look like them.
    static func diskFixture() throws -> DeveloperFixture {
        let fx = try DeveloperFixture()
        try fx.file("Library/Containers/com.utmapp.UTM/Data/Documents/Windows.utm/Data/disk-0.qcow2", bytes: 300_000)
        try fx.file("Parallels/Ubuntu.pvm/harddisk.hdd/harddisk.hds", bytes: 200_000)
        try fx.file("Virtual Machines.localized/Fedora.vmwarevm/Fedora.vmdk", bytes: 200_000)
        try fx.file("Virtual Machines.localized/Open.vmwarevm/Open.vmdk", bytes: 200_000)
        try fx.folder("Virtual Machines.localized/Open.vmwarevm/Open.vmdk.lck")
        try fx.file("VirtualBox VMs/Debian/Debian.vbox", bytes: 2_000)
        try fx.file("VirtualBox VMs/Debian/Debian.vdi", bytes: 300_000)
        try fx.file("Library/Application Support/VirtualBuddy/Sonoma.vbvm/Disk.img", bytes: 200_000)
        for file in ["disk.img", "nvram.bin"] { try fx.file("machines/handmade/\(file)", bytes: 100_000) }
        try fx.file("machines/spare.qcow2", bytes: 250_000)
        // Too small to be a machine's disk, an emulator's disk, and a disk inside a machine.
        try fx.file("machines/tiny.qcow2", bytes: 4_000)
        try fx.file(".android/avd/Pixel.avd/userdata-qemu.img.qcow2", bytes: 250_000)
        try fx.file(".colima/_lima/colima/diffdisk.qcow2", bytes: 250_000)
        return fx
    }

    static func scanner(_ context: AppContext, running: [String]? = []) -> VirtualMachineScanner {
        var scanner = VirtualMachineScanner(context: context, running: running)
        scanner.diskImageBytes = 100_000
        scanner.installerBytes = 100_000
        return scanner
    }

    @Test func machinesAreFoundByWhatTheyLookLikeOnDisk() async throws {
        let fx = try Self.diskFixture()
        let group = await Self.scanner(fx.context()).scan()
        #expect(group.rows.map(\.id) == ["vm.utm", "vm.parallels", "vm.vmware", "vm.virtualBox", "vm.virtualBuddy", "vm.other", "vm.diskImage"])
        #expect(group.rows.map(\.title) == [
            "UTM virtual machines", "Parallels virtual machines", "VMware virtual machines", "VirtualBox virtual machines",
            "VirtualBuddy virtual machines", "Other virtual machines", "Disk images of virtual machines",
        ])
        let parts = group.rows.flatMap(\.parts)
        #expect(parts.map(\.title) == ["Windows", "Ubuntu", "Fedora", "Debian", "Sonoma", "handmade", "spare.qcow2"])
        #expect(parts.allSatisfy { $0.method == .trash && $0.removesMachineFiles && $0.volume == nil })
        #expect(group.rows.allSatisfy { $0.holdsData && $0.defaultSelection(scope: .everything) == .nothing })
        #expect(group.rows.map { $0.parts[0].requiresClosedApps } == [
            ["com.utmapp.UTM"], ["com.parallels.desktop.console"], ["com.vmware.fusion"], ["org.virtualbox.app.VirtualBox"],
            ["codes.rambo.VirtualBuddy"], [], [],
        ])
        // The VMware machine with a lock in it is open in VMware.
        #expect(group.note == "1 running machine is not listed.")
        #expect(group.rows[6].detail == "0 of 1 disk image not changed in 60 days")
    }

    @Test func aMachineNothingChangedInForLongIsMarkedOldAndStillNotSelected() async throws {
        let fx = try Self.diskFixture()
        try fx.age("machines/handmade", days: 90)
        let group = await Self.scanner(fx.context()).scan()
        let row = try #require(group.rows.first { $0.id == "vm.other" })
        #expect(row.parts[0].stale && row.detail == "1 of 1 machine not started in 60 days")
        #expect(row.defaultSelection(scope: .staleOnly) == .nothing)
    }

    @Test func whatARunningProgramNamesOrHasOpenIsLeftOut() async throws {
        let fx = try Self.diskFixture()
        for file in ["disk.img", "nvram.bin"] { try fx.file("machines/second/\(file)", bytes: 100_000) }
        let running = [
            "/opt/homebrew/bin/qemu-system-aarch64 -m 4096 -drive file=\(fx.url("machines/spare.qcow2").path),if=virtio",
            // A disk Apple's framework has open, as the list of running programs carries it.
            fx.url("machines/handmade/disk.img").path,
            "/opt/homebrew/bin/lume run second --no-display",
            "/Applications/Parallels Desktop.app/Contents/MacOS/Parallels VM.app/Contents/MacOS/prl_vm_app --openvm {1234}",
            "/Applications/VirtualBox.app/Contents/MacOS/VBoxHeadless --comment Debian --startvm 99",
        ]
        let group = await Self.scanner(fx.context(), running: running).scan()
        #expect(group.rows.flatMap(\.parts).map(\.title) == ["Windows", "Fedora", "Sonoma"])
        #expect(group.note == "6 running machines are not listed.")
    }

    @Test func nothingIsOfferedWhileTheRunningProgramsAreNotKnown() async throws {
        let fx = try Self.diskFixture()
        let group = await Self.scanner(fx.context(), running: nil).scan()
        #expect(group.rows.isEmpty)
        #expect(group.note == "The running programs could not be listed, so no virtual machine is offered.")
        // A Mac without machines gets no such note.
        let empty = await VirtualMachineScanner(context: try DeveloperFixture().context(), running: nil).scan()
        #expect(empty.isEmpty)
    }

    @Test func excludedMachinesAndAppsThatAreOpenAreRespected() async throws {
        let fx = try Self.diskFixture()
        let context = fx.context(running: ["com.utmapp.UTM"]) { $0.exclusions = ["~/machines"] }
        let group = await Self.scanner(context).scan()
        #expect(!group.rows.contains { $0.id == "vm.other" || $0.id == "vm.diskImage" })
        let utm = try #require(group.rows.first { $0.id == "vm.utm" })
        #expect(utm.blocked == "UTM is open")
    }

    // MARK: - Installer images

    @Test func installerImagesInToolFoldersAreOfferedOnceTheyAreOld() async throws {
        let fx = try DeveloperFixture()
        try fx.file(".tart/cache/IPSWs/old.ipsw", bytes: 300_000)
        try fx.file(".lume/cache/ghcr/new.ipsw", bytes: 200_000)
        try fx.file("Library/Application Support/VirtualBuddy/_Downloads/ubuntu.iso", bytes: 150_000)
        try fx.file("Library/Application Support/VirtualBuddy/_Downloads/small.iso", bytes: 4_000)
        // The user's own downloads belong to Large & Old Files.
        try fx.file("Downloads/macOS.ipsw", bytes: 300_000)
        try fx.file("Documents/install.iso", bytes: 300_000)
        try fx.file("git/os/build/out.iso", bytes: 300_000)
        try fx.age(".tart/cache/IPSWs", days: 90)
        try fx.age("Downloads", days: 90)

        let group = await Self.scanner(fx.context()).scan()
        #expect(group.rows.map(\.id) == ["vm.installers"])
        let row = group.rows[0]
        #expect(row.parts.map(\.title) == ["old.ipsw", "new.ipsw", "ubuntu.iso"])
        #expect(row.parts.map(\.stale) == [true, false, false])
        #expect(row.safe && !row.holdsData && row.parts.allSatisfy { $0.method == .delete })
        #expect(row.detail == "1 of 3 images older than 60 days")
        #expect(row.defaultSelection(scope: .staleOnly) == .stale)
        #expect(row.defaultSelection(scope: .everything) == .stale)
    }

    // MARK: - Cleaning

    @Test func aMachineIsRemovedByItsToolAndTheToolIsAskedAgainFirst() async throws {
        let fx = try Self.lumeFixture()
        let context = fx.contextWithDrives()
        let report = await DeveloperScanner(context: context).scan()
        let cleaner = DeveloperCleaner(context: context, runningCommands: { [] })

        // Nothing of it is selected by Sauber.
        let nothing = await cleaner.clean(report, selection: report.defaultSelection())
        #expect(nothing.outcomes.isEmpty && fx.calls("lume") == ["ls --format json"])

        let summary = await cleaner.clean(report, selection: ["vm.lume@VMStorage": .all, "vm.lume": .all])
        #expect(summary.outcomes.allSatisfy { $0.skipped == nil && $0.failures.isEmpty })
        #expect(Set(fx.calls("lume")) == [
            "ls --format json", "delete alpha --storage external --force", "delete beta --storage external --force",
            "delete local --storage home --force",
        ])
        #expect(!FSScan.exists(fx.systemURL("/Volumes/VMStorage/lume/alpha")) && !fx.exists(".lume/local"))
        #expect(FSScan.exists(fx.systemURL("/Volumes/VMStorage/lume/busy/disk.img")))
        #expect(summary.freedBytes == report.selectedBytes(["vm.lume@VMStorage": .all, "vm.lume": .all]))
        // Nothing was moved by Sauber itself.
        #expect(!fx.exists(".Trash"))
    }

    @Test func aMachineStartedSinceTheScanIsLeftAlone() async throws {
        let fx = try Self.lumeFixture()
        let context = fx.contextWithDrives()
        let report = await DeveloperScanner(context: context).scan()
        let selection: [String: DeveloperSelection] = ["vm.lume@VMStorage": .all]

        // By what the list of running programs shows.
        let named = DeveloperCleaner(context: context, runningCommands: { ["/opt/homebrew/bin/lume run alpha"] })
        let first = await named.clean(report, selection: selection)
        #expect(first.outcomes.first { $0.title == "alpha" }?.skipped == "it is running")
        #expect(FSScan.exists(fx.systemURL("/Volumes/VMStorage/lume/alpha/disk.img")))
        #expect(!FSScan.exists(fx.systemURL("/Volumes/VMStorage/lume/beta")))

        // By what Lume says now.
        let listing = fx.base.appendingPathComponent("lume.json")
        try Data("[\(Self.lumeEntry("alpha", "running", in: "external"))]".utf8).write(to: listing)
        let second = await DeveloperCleaner(context: context, runningCommands: { [] }).clean(report, selection: selection)
        #expect(second.outcomes.first { $0.title == "alpha" }?.skipped == "it is running")
        #expect(second.outcomes.first { $0.title == "beta" }?.skipped == "it is no longer there")

        // And not at all when nobody can say.
        let unknown = await DeveloperCleaner(context: context, runningCommands: { nil }).clean(report, selection: selection)
        #expect(unknown.outcomes.first { $0.title == "alpha" }?.skipped == "Sauber could not check which programs are running")
        try fx.tool("lume", "echo \"$*\" >> \"$LOG\"\nexit 1")
        let silent = await DeveloperCleaner(context: context, runningCommands: { [] }).clean(report, selection: selection)
        #expect(silent.outcomes.first { $0.title == "alpha" }?.skipped == "Lume could not list its machines again")
        #expect(FSScan.exists(fx.systemURL("/Volumes/VMStorage/lume/alpha/disk.img")))
        #expect(!fx.calls("lume").contains { $0.hasPrefix("delete alpha") })
    }

    @Test func machinesOfAppsGoToTheTrashUnlessSomethingStartedThem() async throws {
        let fx = try Self.diskFixture()
        let context = fx.context()
        let group = await Self.scanner(context).scan()
        let report = DeveloperReport(groups: [group], scope: .staleOnly)
        let selection = Dictionary(uniqueKeysWithValues: report.rows.map { ($0.id, DeveloperSelection.all) })
        let qemu = "qemu-system-aarch64 -drive file=\(fx.url("machines/spare.qcow2").path)"
        let summary = await DeveloperCleaner(context: context, runningCommands: { [qemu] }).clean(report, selection: selection)

        #expect(summary.outcomes.first { $0.title == "spare.qcow2" }?.skipped == "it is running")
        #expect(fx.exists("machines/spare.qcow2"))
        #expect(summary.outcomes.filter { $0.skipped == nil }.allSatisfy { $0.failures.isEmpty })
        #expect(fx.children(".Trash") == ["Debian", "Fedora.vmwarevm", "Sonoma.vbvm", "Ubuntu.pvm", "Windows.utm", "handmade"])
        #expect(!fx.exists("Parallels/Ubuntu.pvm") && !fx.exists("machines/handmade"))
        // The one that was open in VMware was never listed.
        #expect(fx.exists("Virtual Machines.localized/Open.vmwarevm/Open.vmdk"))
    }

    @Test func anAppThatIsOpenKeepsItsMachines() async throws {
        let fx = try Self.diskFixture()
        let group = await Self.scanner(fx.context()).scan()
        let report = DeveloperReport(groups: [group], scope: .staleOnly)
        let open = fx.context(running: ["com.parallels.desktop.console"])
        let summary = await DeveloperCleaner(context: open, runningCommands: { [] }).clean(report, selection: ["vm.parallels": .all])
        #expect(summary.outcomes.map(\.skipped) == ["Parallels Desktop is open"])
        #expect(fx.exists("Parallels/Ubuntu.pvm/harddisk.hdd/harddisk.hds"))
    }

    // MARK: - The rules underneath

    @Test func protectedMachineFilesOnlyGoWhenARequestNamesThemAsMachines() throws {
        let fx = try Self.diskFixture()
        let safety = PathSafety(env: fx.context().env)
        let bundle = fx.url("Parallels/Ubuntu.pvm"), disk = fx.url("machines/spare.qcow2")
        for url in [bundle, disk] {
            #expect(!safety.isSafe(url, method: .trash))
            #expect(!safety.isSafe(url, method: .delete))
            #expect(safety.isSafe(url, method: .trash, machineFiles: true))
        }
        // Never something inside a machine, never by emptying it, and no other protected kind.
        #expect(!safety.isSafe(fx.url("Parallels/Ubuntu.pvm/harddisk.hdd"), method: .trash, machineFiles: true))
        #expect(!safety.isSafe(bundle, method: .deleteContents, machineFiles: true))
        try fx.folder("Pictures/Photos.photoslibrary")
        #expect(!safety.isSafe(fx.url("Pictures/Photos.photoslibrary"), method: .trash, machineFiles: true))
        try fx.folder(".ssh")
        #expect(!safety.isSafe(fx.url(".ssh"), method: .trash, machineFiles: true))
    }

    @Test func onlyDisksCountAsOpenFilesOfInterest() {
        #expect(RunningCommands.isDisk("/Users/you/.colima/_lima/_disks/colima/datadisk"))
        #expect(RunningCommands.isDisk("/Volumes/VMStorage/lume/alpha/disk.img"))
        #expect(RunningCommands.isDisk("/Users/you/.android/avd/Pixel.avd/userdata-qemu.img.qcow2"))
        #expect(!RunningCommands.isDisk("/Users/you/Documents/letter.txt"))
        #expect(!RunningCommands.isDisk("/Applications/Some.app/Contents/Resources/boot.img"))
        #expect(!RunningCommands.isDisk("/System/Library/x.img"))
    }
}
