import Foundation
import Testing
@testable import SauberCore

/// `sauber update`.
@Suite struct UpdateCLITests {
    private let folder: TempFolder
    private let github = FakeGitHub()
    private let release = SignedRelease(version: "1.5.0")
    private let context: AppContext
    private let out = StepLog()
    private let err = StepLog()
    private let asked = StepLog()

    init() throws {
        folder = try TempFolder()
        context = .fixture(home: folder.home)
        try release.publish(on: github)
    }

    private func console(answer: Bool? = nil) -> UpdateCLI.Console {
        let out = self.out, err = self.err, asked = self.asked
        return UpdateCLI.Console(
            out: { out.add($0) }, err: { err.add($0) },
            confirm: { question in
                asked.add(question)
                return answer
            })
    }

    private func updater(current: String = "1.4.2", system: UpdateSystem = .unavailable, bundle: URL? = nil) -> Updater {
        Updater(context: context, parts: UpdateParts(
            transport: github, tokens: MemoryTokenStore("ghp_token"), system: system, publicKey: release.publicKey,
            currentVersion: current, bundle: bundle))
    }

    private func run(_ arguments: [String], _ updater: Updater? = nil, answer: Bool? = nil) async -> Int32 {
        await UpdateCLI.run(arguments: arguments, updater: updater ?? self.updater(), console: console(answer: answer))
    }

    @Test func checkSaysWhenThereIsANewerRelease() async {
        #expect(await run(["--check"]) == 0)
        #expect(out.all == ["Sauber 1.5.0 is available (you have 1.4.2): https://github.com/\(AppInfo.repository)/releases/tag/v1.5.0"])
        #expect(err.all.isEmpty)
        #expect(asked.all.isEmpty)
    }

    @Test func checkSaysWhenThisIsTheLatest() async {
        #expect(await run(["--check"], updater(current: "1.5.0")) == 0)
        #expect(out.all == ["Sauber 1.5.0 is the latest release (you have 1.5.0)."])
    }

    @Test func jsonHasTheSameFieldsAsHopsesh() async throws {
        #expect(await run(["--json"]) == 0)
        let text = try #require(out.all.first)
        let object = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(object["current"] as? String == "1.4.2")
        #expect(object["latest"] as? String == "1.5.0")
        #expect(object["newer"] as? Bool == true)
        #expect(object["url"] as? String == "https://github.com/\(AppInfo.repository)/releases/tag/v1.5.0")
        #expect(object.count == 4)
        #expect(asked.all.isEmpty, "--json implies --check")
    }

    @Test func nothingToDoWhenThisIsTheLatest() async {
        #expect(await run([], updater(current: "1.5.0")) == 0)
        #expect(out.all == ["You have the latest release (1.5.0)."])
        #expect(asked.all.isEmpty)
    }

    @Test func anUnreachableGitHubIsAnError() async {
        github.setOffline(true)
        #expect(await run(["--check"]) == 1)
        #expect(out.all.isEmpty)
        #expect(err.all.first?.hasPrefix("Could not check for updates:") == true)
    }

    @Test func aMissingTokenIsExplained() async {
        let updater = Updater(context: context, parts: UpdateParts(transport: FakeGitHub(), currentVersion: "1.4.2"))
        #expect(await run(["--check"], updater) == 1)
        #expect(err.all.first?.contains("token") == true)
    }

    @Test func unknownArgumentsAreRefused() async {
        #expect(await run(["--force"]) == 2)
        #expect(err.all.first?.contains("unknown argument --force") == true)
        #expect(github.asked.isEmpty)
    }

    @Test func helpPrintsTheUsage() async {
        #expect(await run(["--help"]) == 0)
        #expect(out.all == [UpdateCLI.usage])
    }

    @Test func aCopyThatCannotInstallSaysWhy() async {
        // Not inside an app: it can say what is available, not install it.
        #expect(await run(["--yes"]) == 1)
        #expect(out.all.first?.hasPrefix("Sauber 1.5.0 is available") == true)
        #expect(err.all == [InstallBlocker.notInApp.description])
    }

    private func installable() throws -> (Updater, URL) {
        let image = folder.url.appendingPathComponent("image/Sauber.app")
        try makeApp(at: image, version: "1.5.0")
        let installed = folder.home.appendingPathComponent("Applications/Sauber.app")
        try makeApp(at: installed, version: "1.4.2")
        let system = UpdateSystem(
            teamIdentifier: { _ in "TEAM123456" }, verifyCodeSignature: { _, _ in }, assess: { _ in },
            attach: { _, mount in try FileManager.default.copyItem(at: image, to: mount.appendingPathComponent("Sauber.app")) },
            detach: { _ in true },
            copyApp: { from, to in try FileManager.default.copyItem(at: from, to: to) },
            isOnDiskImage: { _ in false }, relaunch: { _ in })
        return (updater(system: system, bundle: installed), installed)
    }

    @Test func asksBeforeInstalling() async throws {
        let (updater, installed) = try installable()
        #expect(await run([], updater, answer: false) == 0)
        #expect(asked.all == ["Install Sauber 1.5.0 (you have 1.4.2)?"])
        #expect(appVersion(at: installed) == "1.4.2", "a no installs nothing")
    }

    @Test func doesNotInstallWhenThereIsNobodyToAsk() async throws {
        let (updater, installed) = try installable()
        #expect(await run([], updater, answer: nil) == 0)
        #expect(out.all.last?.contains("--yes") == true)
        #expect(appVersion(at: installed) == "1.4.2")
    }

    @Test func installsAfterAYes() async throws {
        let (updater, installed) = try installable()
        #expect(await run([], updater, answer: true) == 0)
        #expect(appVersion(at: installed) == "1.5.0")
        #expect(out.all.contains("  Release signature: passed"))
        #expect(out.all.contains("  Notarization: passed"))
        #expect(out.all.contains("Installed Sauber 1.5.0 at \(installed.path)."))
        #expect(err.all.isEmpty)
    }

    @Test func yesInstallsWithoutAsking() async throws {
        let (updater, installed) = try installable()
        #expect(await run(["--yes"], updater) == 0)
        #expect(asked.all.isEmpty)
        #expect(appVersion(at: installed) == "1.5.0")
    }

    @Test func aFailedCheckInstallsNothingAndFails() async throws {
        let (updater, installed) = try installable()
        github.serve(release.address(1), Data("tampered".utf8))
        #expect(await run(["--yes"], updater) == 1)
        #expect(appVersion(at: installed) == "1.4.2")
        #expect(err.all.contains { $0.hasPrefix("  Checksum: failed.") })
        #expect(err.all.last?.hasPrefix("Not installed:") == true)
    }

    @Test func theChecksAreNamedAsInSettings() {
        #expect(UpdateCheckStep.allCases.map(UpdateCLI.name) == ["Release signature", "Checksum", "Apple developer", "Notarization"])
    }
}
