import Foundation
import Testing
@testable import SauberCore

@Suite struct XcodeScanTests {
    static let old = "11111111-1111-4111-8111-111111111111"
    static let recent = "22222222-2222-4222-8222-222222222222"
    static let booted = "33333333-3333-4333-8333-333333333333"
    static let unavailable = "44444444-4444-4444-8444-444444444444"
    static let neverBooted = "55555555-5555-4555-8555-555555555555"

    /// A stand-in Xcode with five simulator devices, and an `xcrun` that lists them the
    /// way simctl does.
    static func simulatorFixture(unavailableUsedDaysAgo days: Int = 7) throws -> DeveloperFixture {
        let fx = try DeveloperFixture()
        try fx.systemFolder("/Applications/Xcode.app")
        let devices = "Library/Developer/CoreSimulator/Devices"
        for udid in [old, recent, booted, unavailable, neverBooted] {
            try fx.file("\(devices)/\(udid)/data/Library/Caches/blob", bytes: 30_000)
            try fx.file("\(devices)/\(udid)/device.plist", bytes: 500)
        }
        try fx.age("\(devices)/\(neverBooted)", days: 200)
        let iso = ISO8601DateFormatter()
        let longAgo = iso.string(from: Date().addingTimeInterval(-90 * 86_400))
        let lastWeek = iso.string(from: Date().addingTimeInterval(-7 * 86_400))
        func device(_ udid: String, _ name: String, state: String = "Shutdown", available: Bool = true, used: String? = nil) -> String {
            let path = fx.url("\(devices)/\(udid)/data").path
            let last = used.map { "\"lastUsedAt\": \"\($0)\"," } ?? ""
            return "{\"dataPath\": \"\(path)\", \"udid\": \"\(udid)\", \(last) \"isAvailable\": \(available), \"state\": \"\(state)\", \"name\": \"\(name)\"}"
        }
        let json = """
        {"devices": {
          "com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
            \(device(old, "iPhone 17", used: longAgo)),
            \(device(recent, "iPhone 18 Pro", used: lastWeek)),
            \(device(booted, "iPhone Air", state: "Booted", used: longAgo)),
            \(device(neverBooted, "iPad mini"))
          ],
          "com.apple.CoreSimulator.SimRuntime.iOS-26-1": [
            \(device(unavailable, "iPhone 16", available: false, used: iso.string(from: Date().addingTimeInterval(-Double(days) * 86_400))))
          ]
        }}
        """
        let listing = fx.base.appendingPathComponent("devices.json")
        try Data(json.utf8).write(to: listing)
        // `simctl delete` removes the device's folder, as the real one does.
        try fx.tool("xcrun", """
        echo "$*" >> "$LOG"
        if [ "$1 $2 $3 $4" = 'simctl list devices -j' ]; then cat '\(listing.path)'; exit 0; fi
        if [ "$1 $2" = 'simctl delete' ]; then rm -rf '\(fx.url(devices).path)'/"$3"; exit 0; fi
        exit 64
        """)
        return fx
    }

    @Test func runtimeNamesReadAsVersions() {
        #expect(SimulatorDevice.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-27-2") == "iOS 27.2")
        #expect(SimulatorDevice.runtimeName("com.apple.CoreSimulator.SimRuntime.watchOS-12-0") == "watchOS 12.0")
        #expect(SimulatorDevice.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4") == "iOS 27.2")
    }

    @Test func staleMeansShutDownAndLongUnused() {
        let now = Date()
        let days90 = now.addingTimeInterval(-90 * 86_400), days7 = now.addingTimeInterval(-7 * 86_400)
        func device(state: String = "Shutdown", available: Bool = true, used: Date?) -> SimulatorDevice {
            SimulatorDevice(udid: Self.old, name: "x", runtime: "iOS 27.2", state: state, isAvailable: available, lastUsed: used)
        }
        #expect(device(used: days90).isStale(created: days90, now: now, days: 60))
        #expect(!device(used: days7).isStale(created: days90, now: now, days: 60))
        // Running devices are never offered, however old.
        #expect(!device(state: "Booted", used: days90).isStale(created: days90, now: now, days: 60))
        #expect(!device(state: "Booting", available: false, used: days90).isStale(created: days90, now: now, days: 60))
        // Another Xcode or a runtime that is not mounted yet makes a device unavailable for a
        // while. One that ran last week stays all the same.
        #expect(!device(available: false, used: days7).isStale(created: days90, now: now, days: 60))
        #expect(device(available: false, used: days90).isStale(created: days90, now: now, days: 60))
        // Never booted: counted from the day it was made.
        #expect(device(used: nil).isStale(created: days90, now: now, days: 60))
        #expect(!device(used: nil).isStale(created: days7, now: now, days: 60))
        // No date at all: left alone.
        #expect(!device(used: nil).isStale(created: nil, now: now, days: 60))
    }

    @Test func simulatorsAreListedWithSimctlAndOnlyOldOnesAreSelected() async throws {
        let fx = try Self.simulatorFixture()
        let found = await XcodeScanner(context: fx.context()).simulators()
        let row = try #require(found.row)
        #expect(found.note == nil)

        // The booted device is not part of the row at all.
        #expect(row.parts.count == 4)
        #expect(!row.parts.contains { $0.id.hasSuffix(Self.booted) })
        let stale = Set(row.parts.filter(\.stale).map { String($0.id.split(separator: ".").last ?? "") })
        #expect(stale == [Self.old, Self.neverBooted])
        #expect(row.detail == "2 of 4 devices not booted in 60 days")
        #expect(row.showsTotal && row.isPartial)
        #expect(row.defaultSelection(scope: .staleOnly) == .stale)
        // "Everything" does not reach for a simulator that is in use.
        #expect(row.defaultSelection(scope: .everything) == .stale)

        // Every device goes through simctl, with its folder only as the thing measured.
        for part in row.parts {
            let udid = String(part.id.split(separator: ".").last ?? "")
            #expect(part.method == .command(tool: "xcrun", arguments: ["simctl", "delete", udid]))
            #expect(part.paths.map(\.path) == [fx.url("Library/Developer/CoreSimulator/Devices/\(udid)").path])
            #expect(part.bytes >= 30_000)
        }
    }

    @Test func theStaleDaysComeFromSettings() async throws {
        let fx = try Self.simulatorFixture()
        let found = await XcodeScanner(context: fx.context { $0.staleSimulatorDays = 5 }).simulators()
        let row = try #require(found.row)
        #expect(row.parts.filter(\.stale).count == 4)
        #expect(row.detail == "4 of 4 devices not booted in 5 days")
    }

    @Test func withoutXcodeSimctlIsNeverStarted() async throws {
        let fx = try DeveloperFixture()
        try fx.file("Library/Developer/CoreSimulator/Devices/\(Self.old)/data/blob", bytes: 30_000)
        try fx.tool("xcrun", "echo \"$*\" >> \"$LOG\"\necho '{\"devices\": {}}'")
        let found = await XcodeScanner(context: fx.context()).simulators()
        #expect(found.row == nil)
        #expect(fx.calls("xcrun").isEmpty)
    }

    @Test func anAnswerSauberCannotReadOffersNothing() async throws {
        let fx = try DeveloperFixture()
        try fx.systemFolder("/Applications/Xcode.app")
        try fx.file("Library/Developer/CoreSimulator/Devices/\(Self.old)/data/blob", bytes: 30_000)
        try fx.tool("xcrun", "echo 'not json'")
        let found = await XcodeScanner(context: fx.context()).simulators()
        #expect(found.row == nil)
        #expect(found.note != nil)
    }

    @Test func aDeviceWhoseFolderDoesNotMatchIsSkipped() async throws {
        let fx = try DeveloperFixture()
        try fx.systemFolder("/Applications/Xcode.app")
        let devices = "Library/Developer/CoreSimulator/Devices"
        try fx.file("\(devices)/\(Self.old)/data/blob", bytes: 30_000)
        try fx.file("\(devices)/not-a-udid/data/blob", bytes: 30_000)
        let elsewhere = fx.url("Elsewhere/\(Self.old)/data").path
        try fx.tool("xcrun", """
        echo '{"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
          {"dataPath": "\(elsewhere)", "udid": "\(Self.old)", "isAvailable": false, "state": "Shutdown", "name": "A"},
          {"udid": "not-a-udid", "isAvailable": false, "state": "Shutdown", "name": "B"}
        ]}}'
        """)
        let found = await XcodeScanner(context: fx.context()).simulators()
        #expect(found.row == nil)
    }

    @Test func deviceSupportVersionsAreReadFromFolderNames() {
        #expect(DeviceSupportFolder.version(in: "iPhone18,2 27.2.1 (24B156)")?.numbers == [27, 2, 1])
        #expect(DeviceSupportFolder.version(in: "16.4 (20E247) arm64e")?.numbers == [16, 4])
        #expect(DeviceSupportFolder.version(in: "iPhone18,2 26.1 (23B85)")?.text == "26.1")
        #expect(DeviceSupportFolder.version(in: "Symbols") == nil)
        #expect(DeviceSupportFolder.version(in: "beta (23B85)") == nil)
        #expect(DeviceSupportFolder.isNewer([27, 2, 1], than: [27, 2]))
        #expect(DeviceSupportFolder.isNewer([27, 2], than: [26, 10, 4]))
        #expect(!DeviceSupportFolder.isNewer([27, 2], than: [27, 2, 0]))
    }

    @Test func theNewestDeviceSupportOfEachPlatformStays() async throws {
        let fx = try DeveloperFixture()
        let ios = "Library/Developer/Xcode/iOS DeviceSupport"
        try fx.file("\(ios)/iPhone18,2 26.1 (23B85)/Symbols/dyld", bytes: 40_000)
        try fx.file("\(ios)/iPhone18,2 27.2 (24C101)/Symbols/dyld", bytes: 40_000)
        try fx.file("\(ios)/iPad16,3 27.2 (24C101)/Symbols/dyld", bytes: 40_000)
        try fx.file("\(ios)/Leftover/Symbols/dyld", bytes: 40_000)
        try fx.file("Library/Developer/Xcode/watchOS DeviceSupport/Watch7,5 12.1 (23S50)/Symbols/dyld", bytes: 40_000)

        let row = try #require(await XcodeScanner(context: fx.context()).deviceSupport())
        let stale = row.parts.filter(\.stale).flatMap(\.paths).map(\.lastPathComponent)
        let fresh = row.parts.filter { !$0.stale }.flatMap(\.paths).map(\.lastPathComponent).sorted()
        #expect(stale == ["iPhone18,2 26.1 (23B85)"])
        #expect(fresh == ["Watch7,5 12.1 (23S50)", "iPad16,3 27.2 (24C101)", "iPhone18,2 27.2 (24C101)"])
        // A folder with no version in its name is never offered.
        #expect(!row.parts.flatMap(\.paths).contains { $0.lastPathComponent == "Leftover" })
        #expect(row.detail == "iOS 26.1 symbols go; iOS 27.2 stays")
        #expect(row.parts.allSatisfy { $0.method == .delete })
        #expect(row.defaultSelection(scope: .staleOnly) == .stale)
        // "Everything" keeps the newest as well.
        #expect(row.defaultSelection(scope: .everything) == .stale)
    }

    @Test func anExcludedSimulatorIsNotOffered() async throws {
        let fx = try Self.simulatorFixture()
        let device = "~/Library/Developer/CoreSimulator/Devices/\(Self.old)"
        // The device itself, or only something inside it: `simctl delete` would take both.
        for path in [device, device + "/data/Library", device.lowercased()] {
            let found = await XcodeScanner(context: fx.context { $0.exclusions = [path] }).simulators()
            let row = try #require(found.row)
            #expect(row.parts.count == 3)
            #expect(!row.parts.contains { $0.id.hasSuffix(Self.old) })
        }
    }

    @Test func anExcludedProjectStaysInDerivedData() async throws {
        let fx = try DeveloperFixture()
        let dd = "Library/Developer/Xcode/DerivedData"
        try fx.file("\(dd)/Keep-ecnkgsqhmomozkhdahfbewbcvpcy/Build/app", bytes: 40_000)
        try fx.file("\(dd)/Old-drgwsgqajkoiomcfzjhrntnzyndf/Build/app", bytes: 40_000)
        let context = fx.context { $0.exclusions = ["~/\(dd)/Keep-ecnkgsqhmomozkhdahfbewbcvpcy"] }
        let report = await DeveloperScanner(context: context).scan()
        let part = try #require(report.row("xcode.derivedData")?.parts.first)
        #expect(part.method == .delete)
        #expect(part.paths.map(\.lastPathComponent) == ["Old-drgwsgqajkoiomcfzjhrntnzyndf"])

        let summary = await DeveloperCleaner(context: context).clean(report, selection: ["xcode.derivedData": .all])
        #expect(summary.outcomes.allSatisfy { $0.failures.isEmpty })
        #expect(fx.children(dd) == ["Keep-ecnkgsqhmomozkhdahfbewbcvpcy"])
    }

    @Test func derivedDataCountsProjectsAndWaitsForXcode() async throws {
        let fx = try DeveloperFixture()
        let dd = "Library/Developer/Xcode/DerivedData"
        try fx.file("\(dd)/Kav-ecnkgsqhmomozkhdahfbewbcvpcy/Build/Products/app", bytes: 40_000)
        try fx.file("\(dd)/Calvin-drgwsgqajkoiomcfzjhrntnzyndf/Index.noindex/db", bytes: 40_000)
        try fx.file("\(dd)/ModuleCache.noindex/a.pcm", bytes: 40_000)

        let row = try #require(await XcodeScanner(context: fx.context()).derivedData())
        #expect(row.detail == "Build products and indexes for 2 projects")
        #expect(row.evidence == "~/Library/Developer/Xcode/DerivedData")
        #expect(row.parts.first?.method == .deleteContents)
        #expect(row.parts.first?.requiresClosedApps == ["com.apple.dt.Xcode"])
        #expect(row.blocked == nil)
        #expect(row.defaultSelection(scope: .staleOnly) == .all)

        let open = try #require(await XcodeScanner(context: fx.context(running: ["com.apple.dt.Xcode"])).derivedData())
        #expect(open.blocked == "Xcode is open")
        #expect(open.defaultSelection(scope: .staleOnly) == DeveloperSelection.nothing)
    }

    @Test func aCustomDerivedDataFolderIsUsedOnlyBelowHome() async throws {
        let fx = try DeveloperFixture()
        try fx.file("Build/DerivedData/App-abcdefghijklmnopqrstuvwxyzab/Build/app", bytes: 40_000)
        func setLocation(_ path: String) throws {
            let plist = try PropertyListSerialization.data(
                fromPropertyList: ["IDECustomDerivedDataLocation": path], format: .binary, options: 0)
            let prefs = try fx.folder("Library/Preferences").appendingPathComponent("com.apple.dt.Xcode.plist")
            try plist.write(to: prefs)
        }
        try setLocation(fx.url("Build/DerivedData").path)
        #expect(XcodeScanner(context: fx.context()).derivedDataFolder().path == fx.url("Build/DerivedData").path)

        try setLocation("/tmp/somewhere-else")
        #expect(XcodeScanner(context: fx.context()).derivedDataFolder().path == fx.url("Library/Developer/Xcode/DerivedData").path)
        try setLocation("DerivedData")
        #expect(XcodeScanner(context: fx.context()).derivedDataFolder().path == fx.url("Library/Developer/Xcode/DerivedData").path)
    }

    @Test func inACustomFolderOnlyWhatXcodeMadeIsOffered() async throws {
        let fx = try DeveloperFixture()
        // Xcode was told to build into the folder the projects themselves are in.
        try fx.file("Work/Projects/App-abcdefghijklmnopqrstuvwxyzab/Build/app", bytes: 40_000)
        try fx.file("Work/Projects/ModuleCache.noindex/a.pcm", bytes: 40_000)
        try fx.file("Work/Projects/my-thesis/thesis.tex", bytes: 40_000)
        try fx.file("Work/Projects/notes.txt", bytes: 4_000)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["IDECustomDerivedDataLocation": fx.url("Work/Projects").path], format: .binary, options: 0)
        try plist.write(to: try fx.folder("Library/Preferences").appendingPathComponent("com.apple.dt.Xcode.plist"))

        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        #expect(report.row("xcode.derivedData")?.detail == "Build products and indexes for 1 project")
        let summary = await DeveloperCleaner(context: context).clean(report, selection: ["xcode.derivedData": .all])
        #expect(summary.outcomes.allSatisfy { $0.failures.isEmpty && $0.skipped == nil })
        #expect(fx.children("Work/Projects") == ["my-thesis", "notes.txt"])
    }
}
