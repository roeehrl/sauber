import Foundation
import Testing
@testable import SauberCore

@Suite struct RunningAppsTests {
    @Test(arguments: [
        ("/Applications/Foo.app/Contents/MacOS/Foo", "/Applications/Foo.app"),
        ("/Applications/Foo.app/Contents/MacOS/bin/foo", "/Applications/Foo.app"),
        ("/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator",
         "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app"),
        ("/Applications/Foo.app/Contents/Library/LoginItems/Agent.app/Contents/MacOS/Agent",
         "/Applications/Foo.app/Contents/Library/LoginItems/Agent.app"),
        ("/Applications/Game.app/Wrapper/Game.app/Game", "/Applications/Game.app/Wrapper/Game.app"),
    ])
    func theMainProgramOfAnAppIsTheApp(program: String, app: String) {
        #expect(RunningApps.app(ofProgram: program) == app)
    }

    @Test(arguments: [
        "/usr/bin/ssh",
        // `git` and the compiler run from inside Xcode while Xcode itself is closed.
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
        "/Applications/Foo.app/Contents/Frameworks/Foo Helper (GPU).app/Contents/MacOS/Foo Helper (GPU)",
        "/Users/you/Library/Developer/CoreSimulator/Devices/1/data/Containers/Bundle/Application/2/Foo.app/Foo",
    ])
    func otherProgramsAreNotApps(program: String) {
        #expect(RunningApps.app(ofProgram: program) == nil)
    }

    /// Starts a small app after the list was read, as when the user opens one during a scan.
    /// The main thread runs no event loop for it.
    @Test func anAppOpenedAfterTheFirstLookIsSeen() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let id = "com.example.standin-\(UUID().uuidString.lowercased())"
        // A program that waits until its input ends, so it cannot outlive the test.
        let source = try h.file("standin.c")
        try "#include <unistd.h>\nint main(void) { char c; while (read(0, &c, 1) > 0) {} return 0; }\n"
            .write(to: source, atomically: true, encoding: .utf8)
        let program = try h.folder("/Applications/Standin.app/Contents/MacOS").appendingPathComponent("Standin")
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": id, "CFBundleExecutable": "Standin"], format: .xml, options: 0)
        try plist.write(to: h.url("/Applications/Standin.app/Contents/Info.plist"))
        let built = try await ProcessRunner.run(
            URL(fileURLWithPath: "/usr/bin/cc"), ["-o", program.path, source.path], timeout: 300)
        try #require(built.ok, "\(built.errorText)")

        let env = SystemEnvironment.live()
        #expect(!env.isRunning(id))

        let app = Process()
        let input = Pipe()
        app.executableURL = program
        app.standardInput = input
        try app.run()
        #expect(env.isRunning(id))
        #expect(env.runningBundleIDs().contains(id))

        try input.fileHandleForWriting.close()
        app.waitUntilExit()
        #expect(!env.isRunning(id))
    }

    /// Steam's own app lies in "Steam.AppBundle/Steam", and a Java app runs the Java inside it.
    @Test func anAppInAnUnusualPlaceIsKnownByWhatMacOSCallsIt() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let script = try h.script("Odd.AppBundle/Odd/Contents/MacOS/odd", "read line")
        let app = Process()
        let input = Pipe()
        app.executableURL = script
        app.standardInput = input
        try app.run()
        let pid = app.processIdentifier
        let known = KnownPrograms(registeredID: { $0 == pid ? "com.example.odd" : nil })
        for _ in 0..<2 {
            #expect(known.bundleIDs(of: try #require(RunningApps.userPrograms())).contains("com.example.odd"))
        }
        try input.fileHandleForWriting.close()
        app.waitUntilExit()
        #expect(!known.bundleIDs(of: try #require(RunningApps.userPrograms())).contains("com.example.odd"))
    }

    @Test func anAppStartedByAScriptIsSeen() async throws {
        let h = try TestHome()
        defer { h.remove() }
        let id = "com.example.script-\(UUID().uuidString.lowercased())"
        let script = try h.script("/Applications/Script.app/Contents/MacOS/start", "read line")
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
        try plist.write(to: h.url("/Applications/Script.app/Contents/Info.plist"))
        let app = Process()
        let input = Pipe()
        app.executableURL = script
        app.standardInput = input
        try app.run()
        #expect(RunningApps.bundleIDs().contains(id))
        try input.fileHandleForWriting.close()
        app.waitUntilExit()
        #expect(!RunningApps.bundleIDs().contains(id))
    }
}
