import Foundation
import Synchronization
import Testing
@testable import SauberCore

@Suite struct OpenAppsTests {
    private func app(_ fx: MenuBarTestHome, _ path: String, id: String, plist: String = "Contents/Info.plist") throws -> String {
        let info = fx.url(path).appendingPathComponent(plist)
        try FileManager.default.createDirectory(at: info.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0).write(to: info)
        return fx.url(path).path
    }

    @Test func anAppOpenedDuringTheScanCounts() throws {
        let fx = try MenuBarTestHome()
        defer { fx.remove() }
        let browser = try app(fx, "Apps/Browser.app", id: "com.example.browser")
        let phone = try app(fx, "Apps/Phone.app", id: "com.example.phone", plist: "Info.plist")
        let programs = Mutex(["/sbin/launchd"])
        // What AppKit knew when the scan started, and goes on saying.
        let start = SystemEnvironment.fixture(home: fx.home, root: fx.root, running: ["com.example.editor"])
        let env = OpenApps.upToDate(start, programs: { programs.withLock { $0 } })
        #expect(env.runningBundleIDs() == ["com.example.editor"])

        programs.withLock { $0 += [browser + "/Contents/MacOS/Browser", phone + "/Phone"] }
        #expect(env.runningBundleIDs() == ["com.example.editor", "com.example.browser", "com.example.phone"])
        #expect(env.isRunning("com.example.browser"))
    }

    @Test func aToolInsideAnAppIsNotTheApp() {
        #expect(OpenApps.app(of: "/Applications/Xcode.app/Contents/MacOS/Xcode") == "/Applications/Xcode.app")
        #expect(OpenApps.app(of: "/Applications/Xcode.app/Contents/Developer/usr/bin/git") == nil)
        #expect(OpenApps.app(of: "/Applications/Sauber.app/Contents/Resources/bin/sauber") == nil)
        #expect(OpenApps.app(of: "/usr/bin/true") == nil)
        #expect(OpenApps.app(of: "") == nil)
    }
}
