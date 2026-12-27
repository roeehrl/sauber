import Foundation
import Testing
@testable import SauberCore

/// Android emulators in a made-up home folder. Nothing here starts or asks a real emulator.
@Suite struct EmulatorTests {
    static func config(image: String?, device: String = "pixel_8", display: String? = nil) -> String {
        var lines = ["AvdId=x", "hw.device.name=\(device)", "hw.ramSize=2048"]
        if let image { lines.append("image.sysdir.1=\(image)") }
        if let display { lines.append("avd.ini.displayname=\(display)") }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Two emulators and three system images. "Pixel_8" has only the snapshot it saves by
    /// itself; "Tablet" also has one its user named. Both have lock files left behind.
    static func fixture() throws -> DeveloperFixture {
        let fx = try DeveloperFixture()
        let avd = ".android/avd"
        for name in ["Pixel_8", "Tablet"] {
            try fx.file("\(avd)/\(name).ini", text: "avd.ini.encoding=UTF-8\npath=/somewhere/\(name).avd\n")
            try fx.file("\(avd)/\(name).avd/snapshots/default_boot/ram.bin", bytes: 400_000)
            try fx.file("\(avd)/\(name).avd/snapshots/default_boot/snapshot.pb", bytes: 2_000)
            try fx.file("\(avd)/\(name).avd/cache.img", bytes: 60_000)
            try fx.file("\(avd)/\(name).avd/cache.img.qcow2", bytes: 20_000)
            try fx.file("\(avd)/\(name).avd/userdata-qemu.img.qcow2", bytes: 300_000)
            try fx.file("\(avd)/\(name).avd/multiinstance.lock", bytes: 0)
            try fx.file("\(avd)/\(name).avd/hardware-qemu.ini.lock", bytes: 0)
        }
        try fx.file("\(avd)/Pixel_8.avd/config.ini", text: config(image: "system-images/android-36/google_apis/arm64-v8a/"))
        try fx.file("\(avd)/Tablet.avd/config.ini", text: config(
            image: "system-images\\android-36\\google_apis\\arm64-v8a\\", device: "pixel_tablet", display: "My Tablet"))
        try fx.file("\(avd)/Tablet.avd/snapshots/before-login/ram.bin", bytes: 400_000)
        for image in ["android-36/google_apis/arm64-v8a", "android-34/google_apis/arm64-v8a", "android-35/google_apis_playstore/arm64-v8a"] {
            try fx.file("Library/Android/sdk/system-images/\(image)/system.img", bytes: 500_000)
        }
        try fx.age("Library/Android/sdk/system-images/android-34", days: 90)
        try fx.age("Library/Android/sdk/system-images/android-36", days: 90)
        return fx
    }

    @Test func settingsAndImagePathsAreRead() {
        let settings = AndroidEmulator.settings("a=1\n hw.device.name = pixel_8 \nnoequals\nimage.sysdir.1=system-images/android-36/x/\n")
        #expect(settings["hw.device.name"] == "pixel_8" && settings["a"] == "1")
        #expect(AndroidEmulator.imagePath("system-images/android-36/google_apis/arm64-v8a/") == "system-images/android-36/google_apis/arm64-v8a")
        #expect(AndroidEmulator.imagePath("system-images\\Android-36\\google_apis\\arm64-v8a\\") == "system-images/android-36/google_apis/arm64-v8a")
        #expect(EmulatorScanner.deviceName("pixel_8") == "Pixel 8")
    }

    @Test func theThreeRowsAreFoundAndOnlyWhatRebuildsItselfIsSelected() async throws {
        let fx = try Self.fixture()
        let group = await EmulatorScanner(context: fx.context()).scan()
        #expect(group.rows.map(\.id) == ["emulators.snapshots", "emulators.devices", "emulators.systemImages"])
        #expect(group.note == nil)
        let avd = fx.url(".android/avd")

        // Lock files are left behind by emulators that ended: both are listed all the same.
        let snapshots = group.rows[0]
        #expect(snapshots.title == "Quick-boot snapshots and caches" && snapshots.detail == "For 2 emulators")
        #expect(snapshots.safe && !snapshots.holdsData && snapshots.defaultSelection(scope: .staleOnly) == .all)
        let pixel = try #require(snapshots.parts.first { $0.id == "emulators.snapshots:Pixel_8" })
        func real(_ urls: [URL]) -> [String] { urls.map { $0.resolvingSymlinksInPath().path } }
        #expect(real(pixel.paths) == real(["snapshots/default_boot", "cache.img", "cache.img.qcow2"].map { avd.appendingPathComponent("Pixel_8.avd/\($0)") }))
        #expect(pixel.method == .delete && pixel.bytes >= 480_000)
        // A snapshot of the user's own was taken with the cache as it was: the cache stays.
        let tablet = try #require(snapshots.parts.first { $0.id == "emulators.snapshots:Tablet" })
        #expect(real(tablet.paths) == real([avd.appendingPathComponent("Tablet.avd/snapshots/default_boot")]))
        #expect(snapshots.why.contains("named yourself are not touched"))

        let devices = group.rows[1]
        #expect(devices.title == "Emulators" && devices.holdsData && devices.defaultSelection(scope: .everything) == .nothing)
        #expect(Set(devices.parts.map(\.title)) == ["Pixel_8 (API 36, Pixel 8)", "My Tablet (API 36, Pixel Tablet)"])
        let device = try #require(devices.parts.first { $0.id == "emulators.device:Pixel_8" })
        #expect(device.method == .trash)
        #expect(real(device.paths) == real([avd.appendingPathComponent("Pixel_8.avd"), avd.appendingPathComponent("Pixel_8.ini")]))
        // Nothing is counted twice: the emulator's size leaves out what the first row counts.
        let whole = FSScan.measure(avd.appendingPathComponent("Pixel_8.avd")).bytes + FSScan.measure(avd.appendingPathComponent("Pixel_8.ini")).bytes
        #expect(device.bytes + pixel.bytes == whole)
        #expect(devices.detail == "0 of 2 emulators not used in 60 days")

        let images = group.rows[2]
        #expect(images.title == "System images no emulator uses")
        // The image both emulators start from is not listed, however old it is.
        #expect(Set(images.parts.map(\.id)) == ["emulators.systemImage:android-34/google_apis/arm64-v8a", "emulators.systemImage:android-35/google_apis_playstore/arm64-v8a"])
        #expect(images.parts.first { $0.id.contains("android-34") }?.stale == true)
        #expect(images.parts.first { $0.id.contains("android-35") }?.stale == false)
        #expect(images.safe && images.defaultSelection(scope: .everything) == .stale)
        #expect(images.parts.allSatisfy { $0.method == .delete })
        #expect(images.detail == "1 of 2 images not touched in 60 days")
    }

    @Test func aRunningEmulatorIsFoundInTheProcessListAndLeftOut() async throws {
        let fx = try Self.fixture()
        let qemu = "/Users/you/Library/Android/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64 -netdelay none -avd Pixel_8 -no-window"
        let group = await EmulatorScanner(context: fx.context(), running: [qemu]).scan()
        #expect(group.rows[0].parts.map(\.id) == ["emulators.snapshots:Tablet"])
        #expect(group.rows[1].parts.map(\.id) == ["emulators.device:Tablet"])
        #expect(group.note == "1 running emulator is not listed.")

        let short = await EmulatorScanner(context: fx.context(), running: ["/sdk/emulator/emulator @Tablet", "node server.js -avd Pixel_8"]).scan()
        #expect(short.rows[0].parts.map(\.id) == ["emulators.snapshots:Pixel_8"])
        // A name that only starts the same is another emulator.
        let other = await EmulatorScanner(context: fx.context(), running: ["qemu-system-aarch64 -avd Pixel_8_Pro"]).scan()
        #expect(other.rows[0].parts.count == 2 && other.note == nil)
    }

    @Test func noEmulatorIsOfferedWhileTheRunningProgramsAreNotKnown() async throws {
        let fx = try Self.fixture()
        let group = await EmulatorScanner(context: fx.context(), running: nil).scan()
        #expect(group.rows.map(\.id) == ["emulators.systemImages"])
        #expect(group.note == "The running programs could not be listed, so no emulator is offered.")
    }

    @Test func withoutEveryEmulatorsSettingsNoSystemImageIsOffered() async throws {
        let fx = try Self.fixture()
        try fx.file(".android/avd/Broken.avd/userdata-qemu.img", bytes: 50_000)
        let group = await EmulatorScanner(context: fx.context()).scan()
        #expect(!group.rows.contains { $0.id == "emulators.systemImages" })
        #expect(group.rows.first { $0.id == "emulators.devices" }?.parts.count == 3)
    }

    @Test func cleaningTakesTheQuickBootSnapshotsAndOldImagesAndNothingElse() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let summary = await DeveloperCleaner(context: context, runningCommands: { [] }).clean(report, selection: report.defaultSelection())
        #expect(summary.outcomes.allSatisfy { $0.skipped == nil && $0.failures.isEmpty })
        #expect(summary.freedBytes == report.totals.safeBytes && summary.freedBytes > 1_300_000)

        let avd = ".android/avd"
        #expect(!fx.exists("\(avd)/Pixel_8.avd/snapshots/default_boot") && !fx.exists("\(avd)/Tablet.avd/snapshots/default_boot"))
        #expect(!fx.exists("\(avd)/Pixel_8.avd/cache.img") && !fx.exists("\(avd)/Pixel_8.avd/cache.img.qcow2"))
        // The snapshot somebody named, and the cache it was taken with.
        #expect(fx.exists("\(avd)/Tablet.avd/snapshots/before-login/ram.bin"))
        #expect(fx.exists("\(avd)/Tablet.avd/cache.img") && fx.exists("\(avd)/Tablet.avd/cache.img.qcow2"))
        for name in ["Pixel_8", "Tablet"] {
            #expect(fx.exists("\(avd)/\(name).avd/userdata-qemu.img.qcow2") && fx.exists("\(avd)/\(name).avd/config.ini"))
            #expect(fx.exists("\(avd)/\(name).ini"))
        }
        let images = "Library/Android/sdk/system-images"
        #expect(!fx.exists("\(images)/android-34/google_apis/arm64-v8a"))
        #expect(fx.exists("\(images)/android-35/google_apis_playstore/arm64-v8a/system.img"))
        #expect(fx.exists("\(images)/android-36/google_apis/arm64-v8a/system.img"))
        #expect(!fx.exists(".Trash"))
    }

    @Test func anEmulatorStartedSinceTheScanKeepsItsSnapshot() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        let selection: [String: DeveloperSelection] = ["emulators.snapshots": .all, "emulators.devices": .all]
        let started = DeveloperCleaner(context: context, runningCommands: { ["qemu-system-aarch64 -avd Pixel_8"] })
        let summary = await started.clean(report, selection: selection)
        #expect(summary.outcomes.filter { $0.id.hasSuffix(":Pixel_8") }.map(\.skipped) == ["it is running", "it is running"])
        #expect(fx.exists(".android/avd/Pixel_8.avd/snapshots/default_boot/ram.bin"))
        // The other one goes to the Trash whole, with its settings file.
        #expect(!fx.exists(".android/avd/Tablet.avd") && !fx.exists(".android/avd/Tablet.ini"))
        #expect(fx.children(".Trash") == ["Tablet.avd", "Tablet.ini"])

        let unknown = await DeveloperCleaner(context: context, runningCommands: { nil }).clean(report, selection: ["emulators.snapshots": .all])
        #expect(unknown.outcomes.first { $0.id.hasSuffix(":Pixel_8") }?.skipped == "Sauber could not check which programs are running")
        #expect(fx.exists(".android/avd/Pixel_8.avd/cache.img"))
    }

    @Test func aSnapshotSavedSinceTheScanKeepsTheCache() async throws {
        let fx = try Self.fixture()
        let context = fx.context()
        let report = await DeveloperScanner(context: context).scan()
        try fx.file(".android/avd/Pixel_8.avd/snapshots/mine/ram.bin", bytes: 10_000)
        let summary = await DeveloperCleaner(context: context, runningCommands: { [] }).clean(report, selection: ["emulators.snapshots": .all])
        #expect(summary.outcomes.first { $0.id.hasSuffix(":Pixel_8") }?.skipped == "a snapshot of your own was saved since the scan")
        #expect(fx.exists(".android/avd/Pixel_8.avd/cache.img.qcow2"))
    }
}
