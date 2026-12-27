import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

/// A virtual machine a tool keeps on an external drive: it is listed with its size, and it
/// is no part of what the app says can be won on the startup disk.
@MainActor @Suite struct OtherDiskTests {
    /// The app's stand-in Mac with a drive at "/Volumes/Drive" and a Lume that has one
    /// stopped machine on it. Nothing here asks a real tool.
    private func context(_ h: AppHome) throws -> AppContext {
        try h.file(".config/lume/config.yaml", bytes: 0)
        try Data("vmLocations:\n  - name: \"drive\"\n    path: \"/Volumes/Drive/lume\"\n".utf8)
            .write(to: h.home.appendingPathComponent(".config/lume/config.yaml"))
        let machine = h.root.appendingPathComponent("Volumes/Drive/lume/big")
        try FileManager.default.createDirectory(at: machine, withIntermediateDirectories: true)
        for file in ["disk.img", "nvram.bin", "config.json"] {
            try Data(repeating: 0x5A, count: 20_000_000).write(to: machine.appendingPathComponent(file))
        }
        let tools = try h.tool("lume", """
        echo '[{"name": "big", "status": "stopped", "locationName": "drive", "diskSize": {"allocated": 60000000}}]'
        """)
        var env = SystemEnvironment.fixture(home: h.home, root: h.root, tools: [tools])
        let volumes = h.root.appendingPathComponent("Volumes").path + "/"
        env.volume = { path, device in path.hasPrefix(volumes) ? device &+ 1 : device }
        let context = AppContext(
            env: env, paths: AppPaths(support: h.home.appendingPathComponent("Library/Application Support/Sauber")),
            settings: SettingsStore(file: nil), log: ActivityLog(directory: nil), journal: TrashJournal(file: nil),
            helper: UnavailableHelper(), moveToTrash: CleanEngine.fixtureTrash(home: h.home))
        context.settings.update {
            $0.hasFinishedFirstRun = true
            $0.updateCheck = .off
        }
        return context
    }

    @Test func aMachineOnAnExternalDriveIsNotSpaceToWinOnTheStartupDisk() async throws {
        let h = try AppHome()
        defer { h.remove() }
        let app = makeApp(try context(h))
        app.startScan()
        #expect(await becomes { app.phase == .results })

        let row = try #require(app.developer.report?.row("vm.lume@Drive"))
        #expect(row.totalBytes >= 60_000_000 && row.detail.hasSuffix("on Drive"))
        // Found, safe and worth a look are figures of the startup disk.
        let found = app.developer.totals.foundBytes, safe = app.safeBytes, review = app.reviewBytes
        #expect(found < 60_000_000 && app.developer.report?.otherDiskBytes == row.totalBytes)
        #expect(app.developer.selectedBytesOnOtherDisks == 0)

        // Ticked by hand, the machine is what the Developer screen's button clears, and the
        // Overview's figures and the free space after a clean stay as they were.
        let free = app.freeAfterCleaning
        app.developer.toggle(row)
        #expect(app.developer.selectedBytesOnOtherDisks == row.totalBytes)
        #expect(app.developer.selectedBytes >= row.totalBytes)
        #expect(app.safeBytes == safe && app.reviewBytes == review && app.freeAfterCleaning == free)
        #expect(app.developer.totals.foundBytes == found)
    }
}
