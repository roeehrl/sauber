import Foundation
import Testing
@testable import SauberCore

@Suite struct AppSignatureTests {
    @Test func findsAppsInBothApplicationsFolders() throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try fx.folder("/Applications/Alpha.app/Contents/MacOS")
        try fx.folder("/Applications/Utilities/Terminal.app/Contents")
        try fx.folder("/Applications/Vendor Suite/Tool.app")
        try fx.folder("/Applications/Vendor Suite/Deeper/Hidden.app")
        try fx.folder("/Applications/.Trashed.app")
        try fx.write("/Applications/readme.txt")
        try fx.folder("~/Applications/Mine.app")
        try fx.folder("~/Documents/NotInstalled.app")

        let names = InstalledApps.find(fx.env).map(\.lastPathComponent)
        #expect(names == ["Alpha.app", "Terminal.app", "Tool.app", "Mine.app"])
    }

    @Test func checksEveryAppAndKeepsTheOrder() async throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let all = (1...40).map { String(format: "App%02d", $0) }
        for name in all { try fx.folder("/Applications/\(name).app") }
        let checker = StubSignatureChecker(kinds: ["App07": .unsigned, "App21": .developer])

        let signatures = await AppSignatureScanner(env: fx.env, checker: checker).scan()
        #expect(signatures.map(\.name) == all)
        #expect(signatures.first { $0.name == "App07" }?.kind == .unsigned)
    }

    @Test func addsUpAsTheMockupSaysIt() {
        var apps = (1...61).map { AppSignature(path: "/Applications/N\($0).app", name: "N\($0)", kind: $0 % 3 == 0 ? .appStore : .notarized) }
        apps += (1...3).map { AppSignature(path: "/Applications/D\($0).app", name: "D\($0)", kind: .developer) }
        let summary = SignatureSummary.summarize(apps)
        #expect(summary.checked == 64)
        #expect(summary.trusted == 61)
        #expect(summary.developerSigned == 3)
        #expect(summary.failing.isEmpty)
        #expect(summary.detail == "61 apps notarised or from the App Store, 3 signed by their developer")
        #expect(summary.verdict == Attention("Valid", tone: .accent))
    }

    @Test func listsTheAppsThatFail() {
        let apps = [
            AppSignature(path: "/Applications/Good.app", name: "Good", kind: .apple),
            AppSignature(path: "/Applications/Zed.app", name: "Zed", kind: .unsigned, problem: "not signed"),
            AppSignature(path: "/Applications/Bent.app", name: "Bent", kind: .broken, problem: "changed"),
            AppSignature(path: "/Applications/Loose.app", name: "Loose", kind: .adHoc, problem: "no identity"),
        ]
        let summary = SignatureSummary.summarize(apps)
        #expect(summary.failing.map(\.name) == ["Bent", "Loose", "Zed"])
        #expect(summary.trusted == 1)
        #expect(summary.verdict == Attention("3 to check", tone: .amber))
        #expect(summary.detail == "Bent, Loose and 1 more have no valid signature; the other app is signed")

        let unsigned = SignatureSummary.summarize(Array(apps.prefix(2)))
        #expect(unsigned.verdict == Attention("1 unsigned", tone: .amber))
        #expect(unsigned.detail == "Zed has no valid signature; the other app is signed")

        let damaged = SignatureSummary.summarize([apps[0], apps[2]])
        #expect(damaged.verdict.text == "1 damaged")
    }

    @Test func noAppsIsNotCalledValid() {
        let summary = SignatureSummary.summarize([])
        #expect(summary.checked == 0)
        #expect(summary.verdict.tone == .neutral)
    }

    /// The real check, on a folder that only looks like an app: it has no signature.
    @Test func aBareFolderFailsTheRealCheck() throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        try fx.write("/Applications/Bare.app/Contents/MacOS/Bare", "#!/bin/sh\necho hello\n")
        try fx.writePlist("/Applications/Bare.app/Contents/Info.plist", [
            "CFBundleIdentifier": "test.sauber.bare", "CFBundleExecutable": "Bare", "CFBundlePackageType": "APPL",
        ])
        let signature = SecurityCodeSignatureChecker().check(fx.url("/Applications/Bare.app"))
        #expect(signature.name == "Bare")
        #expect(signature.kind.fails)
        #expect(signature.problem != nil)
        // The check reads. The app is still there, unchanged.
        #expect(fx.exists("/Applications/Bare.app/Contents/MacOS/Bare"))
    }

    /// An iPhone or iPad app is a wrapper folder with a link to the app that is signed.
    @Test func findsTheSignedBundleInsideAWrapper() throws {
        let fx = try ProtectionFixture()
        defer { fx.cleanUp() }
        let inner = try fx.folder("/Applications/Pad.app/Wrapper/Pad.app")
        let app = fx.url("/Applications/Pad.app")
        try FileManager.default.createSymbolicLink(atPath: app.path + "/WrappedBundle", withDestinationPath: "Wrapper/Pad.app")
        #expect(SecurityCodeSignatureChecker.signedBundle(of: app).path == inner.path)

        // A link that leads out of the app is not followed.
        let odd = try fx.folder("/Applications/Odd.app")
        try FileManager.default.createSymbolicLink(atPath: odd.path + "/WrappedBundle", withDestinationPath: "../Pad.app")
        #expect(SecurityCodeSignatureChecker.signedBundle(of: odd) == odd)
    }

    /// The real check, on an app that ships with macOS.
    @Test func anAppleAppPassesTheRealCheck() {
        let calculator = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        guard FSScan.exists(calculator) else { return }
        let signature = SecurityCodeSignatureChecker().check(calculator)
        #expect(signature.kind == .apple)
        #expect(signature.problem == nil)
    }
}
