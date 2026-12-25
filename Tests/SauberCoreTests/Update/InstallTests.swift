import Foundation
import Synchronization
import Testing
@testable import SauberCore

/// A whole install on a folder of fixtures: the network, the disk image, the code signature
/// and Gatekeeper are stand-ins; the folders, the checks' order, the swap and the clearing
/// away are the real code.
@Suite struct InstallTests {
    private static let team = "TEAM123456"

    private let folder: TempFolder
    private let clock = TestClock()
    private let github = FakeGitHub()
    private let context: AppContext
    private var release = SignedRelease(version: "1.5.0")
    /// What the stand-in disk image holds.
    private let imageApp: URL
    /// The installed app, in a folder below home.
    private let installed: URL

    init() throws {
        folder = try TempFolder()
        context = fixtureContext(home: folder.home, clock: clock)
        imageApp = folder.url.appendingPathComponent("image/Sauber.app")
        try makeApp(at: imageApp, version: "1.5.0")
        installed = folder.home.appendingPathComponent("Applications/Sauber.app")
        try makeApp(at: installed, version: "1.4.2")
        try release.publish(on: github)
    }

    /// Stand-ins for macOS: "attaching" the image copies `imageApp` into the mount point.
    private func system(
        team: String? = InstallTests.team, signedBy: String = InstallTests.team, accepted: Bool = true,
        onDiskImage: Bool = false, steps: StepLog = StepLog()
    ) -> UpdateSystem {
        let imageApp = self.imageApp
        return UpdateSystem(
            teamIdentifier: { _ in team },
            verifyCodeSignature: { app, wanted in
                steps.add("signature \(app.lastPathComponent) \(wanted)")
                guard wanted == signedBy else {
                    throw UpdateError.codeSignatureInvalid("it is signed by team \(signedBy), not by team \(wanted)")
                }
            },
            assess: { app in
                steps.add("gatekeeper \(app.lastPathComponent)")
                guard accepted else { throw UpdateError.gatekeeperRejected("rejected") }
            },
            attach: { _, mount in
                steps.add("attach")
                try FileManager.default.copyItem(at: imageApp, to: mount.appendingPathComponent("Sauber.app"))
            },
            detach: { _ in
                steps.add("detach")
                return true
            },
            copyApp: { from, to in
                steps.add("copy")
                try FileManager.default.copyItem(at: from, to: to)
            },
            isOnDiskImage: { _ in onDiskImage },
            relaunch: { app in steps.add("relaunch \(app.lastPathComponent)") })
    }

    private func updater(
        system: UpdateSystem? = nil, key: String?? = nil, bundle: URL?? = nil, current: String = "1.4.2",
        exchange: @escaping BundleSwap.Exchange = BundleSwap.posixExchange,
        rename: @escaping BundleSwap.Rename = BundleSwap.posixRename
    ) -> Updater {
        Updater(context: context, parts: UpdateParts(
            transport: github, tokens: MemoryTokenStore("ghp_token"), system: system ?? self.system(),
            publicKey: key ?? release.publicKey, currentVersion: current, bundle: bundle ?? installed, exchange: exchange, rename: rename))
    }

    private func latest() async throws -> Release {
        try await ReleaseClient(transport: github, token: { "ghp_token" }).latest()
    }

    /// Everything beside the installed app except the app itself.
    private func leftBeside(_ app: URL) -> [String] {
        FSScan.children(app.deletingLastPathComponent()).map(\.lastPathComponent).filter { $0 != app.lastPathComponent }
    }

    private var downloads: [URL] {
        FSScan.children(context.paths.support.appendingPathComponent("updates"))
    }

    // MARK: - The good path

    @Test func installsTheNewVersionAfterFourChecks() async throws {
        let events = EventLog()
        let steps = StepLog()
        let updater = updater(system: system(steps: steps))
        let done = try await updater.install(try await latest()) { events.add($0) }

        #expect(done == InstalledUpdate(from: "1.4.2", to: "1.5.0", date: clock.date))
        #expect(appVersion(at: installed) == "1.5.0")
        #expect(leftBeside(installed).isEmpty, "the work folder beside the app is gone")
        #expect(downloads.isEmpty, "the download and the mount point are gone")

        // The four checks, each passed, in order, and nothing replaced before the last.
        let checks = events.all.compactMap { event -> String? in
            if case .check(let step, let state) = event { return "\(step.rawValue) \(state)" }
            if event == .stage(.replacing) { return "replacing" }
            return nil
        }
        #expect(checks == [
            "releaseSignature running", "releaseSignature passed",
            "checksum running", "checksum passed",
            "developer running", "developer passed",
            "notarization running", "notarization passed",
            "replacing",
        ])
        #expect(events.all.contains(.downloaded(bytes: Int64(release.image.count), of: Int64(release.image.count))))
        #expect(steps.all == ["attach", "copy", "signature Sauber.app TEAM123456", "gatekeeper Sauber.app", "detach"])
    }

    @Test func writesTheUpdateIntoTheActivityLog() async throws {
        _ = try await updater().install(try await latest())
        let entries = await context.log.entries()
        let update = try #require(entries.first { $0.kind == .update })
        #expect(update.result == "Updated 1.4.2 to 1.5.0")
        #expect(update.date == clock.date)
    }

    @Test func theNewVersionSaysUpdatedOnce() async throws {
        _ = try await updater().install(try await latest())
        // The old version never claims it.
        #expect(updater(current: "1.4.2").takeUnseenUpdate() == nil)
        let seen = try #require(updater(current: "1.5.0").takeUnseenUpdate())
        #expect(seen.from == "1.4.2")
        #expect(seen.to == "1.5.0")
        #expect(updater(current: "1.5.0").takeUnseenUpdate() == nil, "only the first launch after the update")
    }

    @Test func clearsAwayAWorkFolderOutsideHomeToo() async throws {
        // Like /Applications: a place the clean engine does not delete in. The work folder
        // is moved into Sauber's own folder first and removed from there.
        let app = folder.url.appendingPathComponent("Applications/Sauber.app")
        try makeApp(at: app, version: "1.4.2")
        let done = try await updater(bundle: app).install(try await latest())
        #expect(done.leftBehind.isEmpty)
        #expect(appVersion(at: app) == "1.5.0")
        #expect(leftBeside(app).isEmpty)
        #expect(downloads.isEmpty)
        #expect(appVersion(at: installed) == "1.4.2", "another copy is not touched")
    }

    @Test func relaunchOpensTheInstalledApp() async throws {
        let steps = StepLog()
        try updater(system: system(steps: steps)).relaunch()
        #expect(steps.all == ["relaunch Sauber.app"])
        #expect(throws: UpdateError.blocked(.notInApp)) { try updater(bundle: .some(nil)).relaunch() }
    }

    // MARK: - Each check, failing

    /// Runs an install that must fail, and checks that nothing was installed or left behind.
    private func expectRefused(
        _ updater: Updater, failing step: UpdateCheckStep?, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> EventLog {
        let events = EventLog()
        let release = try await latest()
        await #expect(throws: UpdateError.self, sourceLocation: sourceLocation) {
            try await updater.install(release) { events.add($0) }
        }
        #expect(appVersion(at: installed) == "1.4.2", "this version keeps running", sourceLocation: sourceLocation)
        #expect(leftBeside(installed).isEmpty, sourceLocation: sourceLocation)
        #expect(downloads.isEmpty, sourceLocation: sourceLocation)
        #expect(!events.all.contains(.stage(.replacing)), sourceLocation: sourceLocation)
        #expect(updater.takeUnseenUpdate() == nil, sourceLocation: sourceLocation)
        if let step {
            guard case .failed = events.state(of: step) else {
                Issue.record("\(step) should have failed", sourceLocation: sourceLocation)
                return events
            }
            // Checks after the one that failed never ran.
            let order = UpdateCheckStep.allCases
            for later in order[(order.firstIndex(of: step)! + 1)...] {
                #expect(events.state(of: later) == .waiting, sourceLocation: sourceLocation)
            }
        }
        return events
    }

    @Test func refusesChecksumsSignedWithAnotherKey() async throws {
        let other = SignedRelease(version: "1.5.0")
        let events = try await expectRefused(updater(key: other.publicKey), failing: .releaseSignature)
        #expect(github.count(release.address(1)) == 0, "the disk image is not even downloaded")
        #expect(!events.all.contains(.stage(.downloading)))
    }

    @Test func refusesTamperedChecksums() async throws {
        // Someone swaps the list for one that names their own file. The signature no longer fits.
        github.serve(release.address(2), Data("\(Checksums.sha256(of: Data("evil".utf8)))  \(release.imageName)\n".utf8))
        github.serve(release.address(1), Data("evil".utf8))
        _ = try await expectRefused(updater(), failing: .releaseSignature)
    }

    @Test func refusesAReleaseWithoutASignature() async throws {
        var object = try #require(JSONSerialization.jsonObject(with: release.json) as? [String: Any])
        object["assets"] = (object["assets"] as? [[String: Any]])?.filter { $0["name"] as? String != UpdateAssets.signature }
        github.serve(SignedRelease.latest, try JSONSerialization.data(withJSONObject: object))
        let unsigned = try await latest()
        await #expect(throws: UpdateError.unsigned(tag: "v1.5.0")) { try await updater().install(unsigned) }
        #expect(appVersion(at: installed) == "1.4.2")
    }

    @Test func refusesADownloadThatIsNotInTheList() async throws {
        github.serve(release.address(1), Data("a different disk image".utf8))
        _ = try await expectRefused(updater(), failing: .checksum)
    }

    @Test func refusesAListThatDoesNotNameTheDownload() async throws {
        // A validly signed list from another release: it has no entry for this file.
        let list = Data("\(Checksums.sha256(of: release.image))  Sauber-1.4.0.dmg\n".utf8)
        github.serve(release.address(2), list)
        github.serve(release.address(3), try release.signature(of: list))
        let events = try await expectRefused(updater(), failing: .checksum)
        #expect(events.state(of: .releaseSignature) == .passed)
        #expect(github.count(release.address(1)) == 0)
    }

    @Test func refusesAnAppSignedByAnotherTeam() async throws {
        let events = try await expectRefused(updater(system: system(signedBy: "OTHERTEAM1")), failing: .developer)
        #expect(events.state(of: .checksum) == .passed)
    }

    @Test func refusesAnAppGatekeeperRejects() async throws {
        let events = try await expectRefused(updater(system: system(accepted: false)), failing: .notarization)
        #expect(events.state(of: .developer) == .passed)
    }

    @Test func refusesADiskImageWithoutTheApp() async throws {
        try FileManager.default.moveItem(at: imageApp, to: imageApp.deletingLastPathComponent().appendingPathComponent("Other.app"))
        var broken = system()
        let other = imageApp.deletingLastPathComponent().appendingPathComponent("Other.app")
        broken.attach = { _, mount in try FileManager.default.copyItem(at: other, to: mount.appendingPathComponent("Other.app")) }
        _ = try await expectRefused(updater(system: broken), failing: nil)
    }

    @Test func refusesAnAppThatIsNotTheVersionTheReleaseNames() async throws {
        try makeApp(at: imageApp, version: "1.3.0")
        _ = try await expectRefused(updater(), failing: nil)
        try makeApp(at: imageApp, version: "1.5.0", bundleID: "com.example.other")
        _ = try await expectRefused(updater(), failing: nil)
    }

    @Test func putsTheOldAppBackWhenTheSwapFails() async throws {
        let calls = Counter()
        let failingSecond: BundleSwap.Rename = { from, to in
            if calls.next() == 2 { throw POSIXError(.EACCES) }
            try BundleSwap.posixRename(from, to)
        }
        let events = EventLog()
        let release = try await latest()
        await #expect(throws: UpdateError.self) {
            try await updater(exchange: { _, _ in throw POSIXError(.ENOTSUP) }, rename: failingSecond).install(release) { events.add($0) }
        }
        #expect(UpdateCheckStep.allCases.allSatisfy { events.state(of: $0) == .passed })
        #expect(appVersion(at: installed) == "1.4.2", "the old app is back in its place")
        #expect(leftBeside(installed).isEmpty)
        #expect(downloads.isEmpty)
        let entries = await context.log.entries()
        #expect(!entries.contains { $0.kind == .update })
    }

    @Test func theOnlyCopyIsNeverClearedAway() async throws {
        // Both the move in and the move back fail: the old app exists only in the work folder.
        let calls = Counter()
        let onlyFirst: BundleSwap.Rename = { from, to in
            if calls.next() > 1 { throw POSIXError(.EIO) }
            try BundleSwap.posixRename(from, to)
        }
        let updater = updater(exchange: { _, _ in throw POSIXError(.ENOTSUP) }, rename: onlyFirst)
        let release = try await latest()
        await #expect(throws: UpdateError.self) { try await updater.install(release) }
        #expect(!FSScan.exists(installed))
        let work = try #require(FSScan.children(installed.deletingLastPathComponent()).first)
        #expect(appVersion(at: work.appendingPathComponent("previous.app")) == "1.4.2")
        #expect(downloads.isEmpty, "the download goes all the same")

        // The next start leaves it alone too, however old it is.
        try age(work, hours: 48)
        await updater.cleanUpLeftovers()
        #expect(appVersion(at: work.appendingPathComponent("previous.app")) == "1.4.2")
    }

    @Test func anInstallThatIsStoppedStillClearsUpAfterItself() async throws {
        // Stopped while macOS looks at the new app: nothing is replaced, nothing is left.
        var stopping = system()
        stopping.assess = { _ in withUnsafeCurrentTask { $0?.cancel() } }
        let updater = updater(system: stopping)
        let release = try await latest()
        let install = Task { try await updater.install(release) }
        await #expect(throws: CancellationError.self) { try await install.value }
        #expect(appVersion(at: installed) == "1.4.2")
        #expect(leftBeside(installed).isEmpty)
        #expect(downloads.isEmpty)
    }

    @Test func refusesWhatIsNotNewer() async throws {
        let release = try await latest()
        await #expect(throws: UpdateError.alreadyNewest("1.5.0")) {
            try await updater(current: "1.5.0").install(release)
        }
        await #expect(throws: UpdateError.alreadyNewest("2.0.0")) {
            try await updater(current: "2.0.0").install(release)
        }
        #expect(github.count(release.asset(UpdateAssets.checksums)!.apiURL) == 0)
    }

    // MARK: - Where Sauber may replace itself

    @Test func aBuildWithoutTheReleaseKeyChecksButNeverInstalls() async throws {
        let updater = updater(key: .some(nil))
        #expect(updater.installBlocker() == .noReleaseKey)
        let status = try await updater.checkNow()
        #expect(status.isNewer, "it can still check")
        await #expect(throws: UpdateError.blocked(.noReleaseKey)) { try await updater.install(status.release) }
        #expect(github.count(release.address(2)) == 0, "nothing of the release is fetched")
        #expect(appVersion(at: installed) == "1.4.2")
        #expect(self.updater(key: "").installBlocker() == .noReleaseKey)
    }

    @Test func refusesOutsideAnApp() {
        #expect(updater(bundle: .some(nil)).installBlocker() == .notInApp)
        #expect(updater(bundle: folder.url.appendingPathComponent("bin/sauber")).installBlocker() == .notInApp)
    }

    @Test func refusesATranslocatedCopy() {
        let path = "/private/var/folders/ab/cd/T/AppTranslocation/6F0F6E2C-1111-2222-3333-444455556666/d/Sauber.app"
        let blocker = updater(bundle: URL(fileURLWithPath: path)).installBlocker()
        #expect(blocker == .translocated)
        #expect(blocker?.description.contains("Applications folder") == true)
    }

    @Test func refusesFromADiskImage() async throws {
        let updater = updater(system: system(onDiskImage: true))
        #expect(updater.installBlocker() == .onDiskImage)
        let release = try await latest()
        await #expect(throws: UpdateError.blocked(.onDiskImage)) { try await updater.install(release) }
        #expect(InstallBlocker.onDiskImage.description.contains("disk image"))
    }

    @Test func refusesInAFolderItCannotWriteTo() throws {
        let locked = folder.url.appendingPathComponent("Locked")
        try makeApp(at: locked.appendingPathComponent("Sauber.app"), version: "1.4.2")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        guard case .notWritable = updater(bundle: locked.appendingPathComponent("Sauber.app")).installBlocker() else {
            Issue.record("a read-only folder must block the install")
            return
        }
    }

    @Test func refusesWhenTheRunningCopyHasNoDeveloperSignature() {
        #expect(updater(system: system(team: nil)).installBlocker() == .notSignedByDeveloper)
    }

    @Test func aGoodSetupHasNoBlocker() {
        #expect(updater().installBlocker() == nil)
    }

    // MARK: - What an interrupted update leaves

    private func age(_ url: URL, hours: Double) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: clock.date.addingTimeInterval(-hours * 3600)], ofItemAtPath: url.path)
    }

    @Test func clearsAwayOldWorkFoldersAtTheNextStart() async throws {
        let parent = installed.deletingLastPathComponent()
        let old = parent.appendingPathComponent(".sauber-update-01d00000")
        let young = parent.appendingPathComponent(".sauber-update-0e000000")
        let unrelated = parent.appendingPathComponent(".other-app-update-1")
        for folder in [old, young, unrelated] {
            try makeApp(at: folder.appendingPathComponent("Sauber.app"), version: "1.5.0")
        }
        let updates = context.paths.support.appendingPathComponent("updates")
        let oldDownload = updates.appendingPathComponent("01d00000")
        let youngDownload = updates.appendingPathComponent("0e000000")
        for folder in [oldDownload, youngDownload] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("mnt"), withIntermediateDirectories: true)
            try Data("image".utf8).write(to: folder.appendingPathComponent("Sauber-1.5.0.dmg"))
        }
        try age(old, hours: 2)
        try age(unrelated, hours: 2)
        try age(oldDownload, hours: 2)
        try age(young, hours: 0.5)
        try age(youngDownload, hours: 0.5)

        await updater().cleanUpLeftovers()

        #expect(!FSScan.exists(old), "left by an update that stopped more than an hour ago")
        #expect(!FSScan.exists(oldDownload))
        #expect(FSScan.exists(young), "may belong to an update that is running now")
        #expect(FSScan.exists(youngDownload))
        #expect(FSScan.exists(unrelated), "not Sauber's")
        #expect(appVersion(at: installed) == "1.4.2")
    }

    @Test func clearsAwayOnlyWhatItMade() async throws {
        let parent = installed.deletingLastPathComponent()
        let updates = context.paths.support.appendingPathComponent("updates")
        // Names Sauber never gives, in both places.
        let strangers = [
            parent.appendingPathComponent(".sauber-update-"),
            parent.appendingPathComponent(".sauber-update-my notes"),
            updates.appendingPathComponent("Documents"),
            updates.appendingPathComponent("leftover-notes"),
        ]
        for folder in strangers {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try age(folder, hours: 48)
        }
        await updater().cleanUpLeftovers()
        for folder in strangers { #expect(FSScan.exists(folder), "\(folder.lastPathComponent)") }
    }

    @Test func neverClearsAwayThroughALink() async throws {
        // Sauber's own folder is a link to a folder of the user's.
        let documents = folder.home.appendingPathComponent("Documents/deadbeef")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        try age(documents, hours: 48)
        try FileManager.default.createDirectory(at: context.paths.support, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: context.paths.support.appendingPathComponent("updates"),
            withDestinationURL: documents.deletingLastPathComponent())
        await updater().cleanUpLeftovers()
        #expect(FSScan.exists(documents))
    }

    @Test func clearsAwayOldWorkFoldersOutsideHome() async throws {
        let app = folder.url.appendingPathComponent("Applications/Sauber.app")
        try makeApp(at: app, version: "1.4.2")
        let old = app.deletingLastPathComponent().appendingPathComponent(".sauber-update-01d00000")
        try makeApp(at: old.appendingPathComponent("previous.app"), version: "1.4.1")
        try age(old, hours: 3)
        await updater(bundle: app).cleanUpLeftovers()
        #expect(!FSScan.exists(old))
        #expect(downloads.isEmpty)
        #expect(appVersion(at: app) == "1.4.2")
    }

    @Test func leavesAFolderAloneWhileItsDiskImageIsStillMounted() async throws {
        let stuck = context.paths.support.appendingPathComponent("updates/57c00000")
        try FileManager.default.createDirectory(at: stuck.appendingPathComponent("mnt"), withIntermediateDirectories: true)
        try age(stuck, hours: 5)
        var system = system()
        system.detach = { _ in false }
        await updater(system: system).cleanUpLeftovers()
        #expect(FSScan.exists(stuck), "fail closed: what cannot be ejected is not removed")
    }

    @Test func aFailedEjectIsReportedAndNothingBelowItIsRemoved() async throws {
        var system = system()
        system.detach = { _ in false }
        let done = try await updater(system: system).install(try await latest())
        #expect(appVersion(at: installed) == "1.5.0", "the install itself went through")
        #expect(done.leftBehind.count == 1)
        #expect(downloads.count == 1, "the folder with the mount point stays")
        #expect(leftBeside(installed).isEmpty, "the work folder beside the app is still cleared away")
        #expect(updater(current: "1.5.0").takeUnseenUpdate()?.leftBehind == done.leftBehind)
    }
}
