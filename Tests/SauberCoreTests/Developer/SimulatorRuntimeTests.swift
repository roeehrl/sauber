import Foundation
import Testing
@testable import SauberCore

/// Simulator runtimes, the simulators' caches, and Colima disks whose profile is gone, all
/// with stand-in tools.
@Suite struct SimulatorRuntimeTests {
    static let current = "AAAAAAAA-1111-4111-8111-111111111111"
    static let unused = "BBBBBBBB-2222-4222-8222-222222222222"
    static let usedLately = "CCCCCCCC-3333-4333-8333-333333333333"
    static let onlyTV = "DDDDDDDD-4444-4444-8444-444444444444"
    static let system = "EEEEEEEE-5555-4555-8555-555555555555"
    static let withDevice = "FFFFFFFF-6666-4666-8666-666666666666"

    static func runtime(
        _ key: String, _ identifier: String, version: String, usedDaysAgo: Int?, platform: String = "com.apple.platform.iphonesimulator",
        deletable: Bool = true, state: String = "Ready", bytes: Int = 8_000_000_000
    ) -> String {
        let used = usedDaysAgo.map { "\"lastUsedAt\": \"\(ISO8601DateFormatter().string(from: Date().addingTimeInterval(-Double($0) * 86_400)))\"," } ?? ""
        return """
        "\(key)": {"build": "24B\(key.prefix(2))", "deletable": \(deletable), "identifier": "\(key)", \(used)
          "platformIdentifier": "\(platform)", "runtimeIdentifier": "\(identifier)", "sizeBytes": \(bytes),
          "state": "\(state)", "version": "\(version)"}
        """
    }

    /// Xcode with seven runtimes. `devices` says which runtimes have simulators, and in
    /// which state; `simctl runtime delete` only writes down that it was called.
    static func fixture(devices: [String: String] = ["iOS-27-2": "Shutdown", "iOS-26-0": "Shutdown"]) throws -> DeveloperFixture {
        let fx = try DeveloperFixture()
        try fx.systemFolder("/Applications/Xcode.app")
        let prefix = "com.apple.CoreSimulator.SimRuntime."
        let runtimes = [
            runtime(current, prefix + "iOS-27-2", version: "27.2", usedDaysAgo: 1),
            runtime(unused, prefix + "iOS-26-1", version: "26.1", usedDaysAgo: 90),
            runtime(usedLately, prefix + "iOS-25-4", version: "25.4", usedDaysAgo: 7),
            runtime(onlyTV, prefix + "tvOS-26-0", version: "26.0", usedDaysAgo: 200, platform: "com.apple.platform.appletvsimulator"),
            runtime(system, prefix + "iOS-25-0", version: "25.0", usedDaysAgo: 300, deletable: false),
            runtime(withDevice, prefix + "iOS-26-0", version: "26.0", usedDaysAgo: 120),
            runtime("--force", prefix + "iOS-24-0", version: "24.0", usedDaysAgo: 400),
            runtime("99999999-7777-4777-8777-777777777777", prefix + "iOS-23-0", version: "23.0", usedDaysAgo: 400, state: "Deleting"),
        ]
        let list = fx.base.appendingPathComponent("runtimes.json")
        try Data("{\(runtimes.joined(separator: ","))}".utf8).write(to: list)
        let made = devices.keys.sorted().enumerated().map { i, name in
            "\"\(prefix)\(name)\": [{\"udid\": \"0000000\(i)-0000-4000-8000-000000000000\", \"name\": \"iPhone\", \"state\": \"\(devices[name] ?? "Shutdown")\", \"isAvailable\": true}]"
        }
        let deviceList = fx.base.appendingPathComponent("devices.json")
        try Data("{\"devices\": {\(made.joined(separator: ","))}}".utf8).write(to: deviceList)
        try fx.tool("xcrun", """
        echo "$*" >> "$LOG"
        if [ "$1 $2 $3 $4" = 'simctl runtime list -j' ]; then cat '\(list.path)'; exit 0; fi
        if [ "$1 $2 $3 $4" = 'simctl list devices -j' ]; then cat '\(deviceList.path)'; exit 0; fi
        if [ "$1 $2 $3" = 'simctl runtime delete' ]; then exit 0; fi
        exit 64
        """)
        return fx
    }

    @Test func aRuntimeIsSelectedOnlyWhenNothingUsesItAndANewerOneIsThere() async throws {
        let fx = try Self.fixture()
        let row = try #require(await XcodeScanner(context: fx.context()).runtimes())
        #expect(row.id == "xcode.runtimes" && row.title == "Simulator runtimes")
        // The one the system keeps, the one being deleted and the one with a key that is no
        // UUID are not listed at all.
        #expect(Set(row.parts.map(\.id)) == Set([Self.current, Self.unused, Self.usedLately, Self.onlyTV, Self.withDevice].map { "xcode.runtimes." + $0 }))
        func part(_ key: String) -> DeveloperPart? { row.parts.first { $0.id == "xcode.runtimes." + key } }
        #expect(part(Self.unused)?.stale == true)
        #expect(part(Self.current)?.stale == false)       // simulators are made for it
        #expect(part(Self.usedLately)?.stale == false)    // used a week ago
        #expect(part(Self.onlyTV)?.stale == false)        // the newest of its platform
        #expect(part(Self.withDevice)?.stale == false)    // old, but a simulator is made for it
        #expect(part(Self.unused)?.method == .command(tool: "xcrun", arguments: ["simctl", "runtime", "delete", Self.unused]))
        #expect(part(Self.unused)?.title == "iOS 26.1 (24BBB) simulator runtime")
        #expect(part(Self.unused)?.bytes == 8_000_000_000)
        #expect(row.safe && !row.holdsData)
        #expect(row.defaultSelection(scope: .staleOnly) == .stale && row.defaultSelection(scope: .everything) == .stale)
        #expect(row.detail == "1 of 5 runtimes have no simulator and were not used in 60 days")
        #expect(row.whatHappens.contains("show as unavailable"))
    }

    @Test func noRuntimeIsSelectedWhenTheSimulatorsCannotBeListed() async throws {
        let fx = try Self.fixture()
        let list = fx.base.appendingPathComponent("runtimes.json")
        try fx.tool("xcrun", "if [ \"$3\" = 'list' ] && [ \"$2\" = 'runtime' ]; then cat '\(list.path)'; exit 0; fi\nexit 1")
        let row = try #require(await XcodeScanner(context: fx.context()).runtimes())
        #expect(row.parts.count == 5 && row.parts.allSatisfy { !$0.stale })
        #expect(row.defaultSelection(scope: .everything) == .nothing)
        // And without Xcode, simctl is not asked at all.
        let bare = try DeveloperFixture()
        try bare.tool("xcrun", "echo \"$*\" >> \"$LOG\"\nexit 1")
        #expect(await XcodeScanner(context: bare.context()).runtimes() == nil)
        #expect(bare.calls("xcrun").isEmpty)
    }

    @Test func theUnusedRuntimeIsDeletedBySimctlAndItsSizeCounts() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        #expect(report.totals.safeBytes == 8_000_000_000)
        let summary = await DeveloperCleaner(context: context, runningCommands: { [] }).clean(report, selection: report.defaultSelection())
        #expect(summary.outcomes.map(\.id) == ["xcode.runtimes." + Self.unused])
        #expect(summary.freedBytes == 8_000_000_000 && summary.removedItems == 1)
        #expect(fx.calls("xcrun").filter { $0.contains("delete") } == ["simctl runtime delete " + Self.unused])
    }

    @Test func aRuntimeInUseAgainIsLeftAlone() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()

        // A simulator was made for the unused one, and the one chosen by hand has one booted.
        let later = try Self.fixture(devices: ["iOS-27-2": "Booted", "iOS-26-1": "Shutdown"])
        try FileManager.default.removeItem(at: fx.tools.appendingPathComponent("xcrun"))
        try FileManager.default.copyItem(at: later.tools.appendingPathComponent("xcrun"), to: fx.tools.appendingPathComponent("xcrun"))
        let summary = await DeveloperCleaner(context: context, runningCommands: { [] }).clean(report, selection: ["xcode.runtimes": .all])
        func skipped(_ key: String) -> String? { summary.outcomes.first { $0.id == "xcode.runtimes." + key }?.skipped }
        #expect(skipped(Self.unused) == "a simulator was made for it since the scan")
        #expect(skipped(Self.current) == "a simulator that uses it is running")
        // Chosen by hand and nothing running on it: it goes.
        #expect(skipped(Self.usedLately) == nil)
        #expect(Set(later.calls("xcrun").filter { $0.contains("delete") }) == [
            "simctl runtime delete " + Self.usedLately, "simctl runtime delete " + Self.onlyTV, "simctl runtime delete " + Self.withDevice,
        ])
    }

    // MARK: - Caches

    @Test func simulatorCachesPreviewsAndTestClonesAreEmptied() async throws {
        let fx = try Self.fixture()
        try fx.file("Library/Developer/CoreSimulator/Caches/dyld/cache.bin", bytes: 90_000)
        try fx.file("Library/Developer/Xcode/UserData/Previews/Simulator Devices/ABC/data/x", bytes: 70_000)
        try fx.folder("Library/Developer/XCTestDevices")
        let context = fx.context()
        let row = try #require(XcodeScanner(context: context).simulatorCaches())
        #expect(row.id == "xcode.simulatorCaches" && row.title == "Simulator caches, previews and test clones")
        // The empty folder has no part.
        #expect(row.parts.map(\.id) == ["xcode.simulatorCaches.caches", "xcode.simulatorCaches.previews"])
        #expect(row.parts.allSatisfy { $0.method == .deleteContents && $0.requiresClosedApps == ["com.apple.dt.Xcode", "com.apple.iphonesimulator"] })
        #expect(row.safe && row.defaultSelection(scope: .staleOnly) == .all && row.blocked == nil)

        let open = try #require(XcodeScanner(context: fx.context(running: ["com.apple.iphonesimulator"])).simulatorCaches())
        #expect(open.blocked == "Simulator is open" && open.defaultSelection(scope: .staleOnly) == .nothing)

        let report = DeveloperReport(groups: [DeveloperGroup(id: .xcode, rows: [row])], scope: .staleOnly)
        let summary = await DeveloperCleaner(context: context, runningCommands: { [] }).clean(report, selection: report.defaultSelection())
        #expect(summary.freedBytes >= 160_000 && summary.outcomes.allSatisfy { $0.failures.isEmpty })
        #expect(fx.children("Library/Developer/CoreSimulator/Caches").isEmpty)
        #expect(fx.exists("Library/Developer/Xcode/UserData/Previews/Simulator Devices"))
        #expect(fx.children("Library/Developer/Xcode/UserData/Previews/Simulator Devices").isEmpty)
    }

    // MARK: - Colima disks without a profile

    /// Colima with a running and a stopped profile, and data disks: two of profiles, one
    /// left behind, one attached to a machine, one beside a machine folder.
    static func colimaFixture() throws -> DeveloperFixture {
        let fx = try DeveloperFixture()
        for instance in ["colima", "colima-build", "colima-half"] { try fx.file(".colima/_lima/\(instance)/diffdisk", bytes: 40_000) }
        for instance in ["colima", "colima-build", "colima-gone", "colima-attached", "colima-half"] {
            try fx.file(".colima/_lima/_disks/\(instance)/datadisk", bytes: 80_000)
        }
        try fx.file(".colima/_lima/_disks/notes/datadisk", bytes: 80_000)
        try FileManager.default.createSymbolicLink(
            at: fx.url(".colima/_lima/_disks/colima-attached/in_use_by"), withDestinationURL: fx.url(".colima/_lima/colima-attached"))
        try colima(fx, profiles: ["default": "Running", "build": "Stopped"])
        return fx
    }

    static func colima(_ fx: DeveloperFixture, profiles: [String: String]) throws {
        let lines = profiles.keys.sorted().map { "echo '{\"name\":\"\($0)\",\"status\":\"\(profiles[$0] ?? "")\"}'" }
        try fx.tool("colima", """
        echo "$*" >> "$LOG"
        if [ "$1 $2" = 'list -j' ]; then
        \(lines.joined(separator: "\n"))
        exit 0; fi
        exit 64
        """)
    }

    @Test func aColimaDiskWithoutAProfileIsListedAndNeverSelected() async throws {
        let fx = try Self.colimaFixture()
        let row = try #require(await ContainerScanner(context: fx.context()).orphanDiskRow(running: []))
        #expect(row.id == "containers.orphanDisks" && row.title == "Colima disks without a profile")
        #expect(row.parts.map(\.id) == ["containers.orphanDisk.colima-gone"])
        #expect(row.parts[0].method == .trash && row.parts[0].paths.map { $0.resolvingSymlinksInPath() } == [fx.url(".colima/_lima/_disks/colima-gone").resolvingSymlinksInPath()])
        #expect(row.holdsData && row.defaultSelection(scope: .everything) == .nothing)
        #expect(row.detail == "1 data disk whose profile is gone")
        #expect(fx.calls("colima") == ["list -j"])

        // A running program that names it, an unknown list of programs, a silent Colima.
        let agent = "/opt/homebrew/bin/limactl hostagent --pidfile /x/ha.pid colima-gone"
        #expect(await ContainerScanner(context: fx.context()).orphanDiskRow(running: [agent]) == nil)
        #expect(await ContainerScanner(context: fx.context()).orphanDiskRow(running: [fx.url(".colima/_lima/_disks/colima-gone/datadisk").path]) == nil)
        #expect(await ContainerScanner(context: fx.context()).orphanDiskRow(running: nil) == nil)
        try fx.tool("colima", "exit 1")
        #expect(await ContainerScanner(context: fx.context()).orphanDiskRow(running: []) == nil)
    }

    @Test func theDiskGoesToTheTrashUnlessAProfileWasMadeForItSince() async throws {
        let fx = try Self.colimaFixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        #expect(report.group(.containers)?.rows.map(\.id).contains("containers.orphanDisks") == true)
        let selection: [String: DeveloperSelection] = ["containers.orphanDisks": .all]

        try Self.colima(fx, profiles: ["default": "Running", "build": "Stopped", "gone": "Stopped"])
        let kept = await DeveloperCleaner(context: context, runningCommands: { [] }).clean(report, selection: selection)
        #expect(kept.outcomes.map(\.skipped) == ["a profile uses it again"])
        #expect(fx.exists(".colima/_lima/_disks/colima-gone/datadisk"))

        try Self.colima(fx, profiles: ["default": "Running", "build": "Stopped"])
        let summary = await DeveloperCleaner(context: context, runningCommands: { [] }).clean(report, selection: selection)
        #expect(summary.outcomes.allSatisfy { $0.skipped == nil && $0.failures.isEmpty } && summary.freedBytes >= 80_000)
        #expect(!fx.exists(".colima/_lima/_disks/colima-gone") && fx.children(".Trash") == ["colima-gone"])
        #expect(fx.exists(".colima/_lima/_disks/colima-build/datadisk") && fx.exists(".colima/_lima/_disks/colima-attached/datadisk"))
        #expect(fx.calls("colima").allSatisfy { $0 == "list -j" || $0 == "delete --help" })
    }
}
