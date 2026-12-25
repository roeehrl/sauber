import Foundation
import Testing
@testable import SauberCore

@Suite struct AccessProbeTests {
    private let mail = "~/Library/Mail"
    private let safari = "~/Library/Safari"
    private let messages = "~/Library/Messages"
    private let permissions = "~/Library/Application Support/com.apple.TCC"

    // MARK: - The decision

    @Test func oneReadableFolderIsProofOfAccess() {
        #expect(AccessProbe.decide([.readable]) == .granted)
        #expect(AccessProbe.decide([.denied, .denied, .readable, .absent]) == .granted)
        #expect(AccessProbe.decide([.unclear, .readable]) == .granted)
    }

    @Test func refusalsWithoutAReadableFolderMeanMissing() {
        #expect(AccessProbe.decide([.denied]) == .missing)
        #expect(AccessProbe.decide([.denied, .denied, .denied, .absent]) == .missing)
        #expect(AccessProbe.decide([.unclear, .denied]) == .missing)
    }

    @Test func nothingToGoOnMeansUnknown() {
        #expect(AccessProbe.decide([]) == .unknown)
        #expect(AccessProbe.decide([.absent, .absent, .absent, .absent]) == .unknown)
        #expect(AccessProbe.decide([.unclear, .absent]) == .unknown)
    }

    // MARK: - On fixtures

    @Test func noGuardedFolderPresentIsUnknown() throws {
        let fx = try AccessFixture()
        try fx.folder("~/Library/Caches")
        let report = AccessProbe.report(fx.env)
        #expect(report.result == .unknown)
        #expect(report.folders.map(\.access) == [.absent, .absent, .absent, .absent])
        #expect(report.stillGuarded.isEmpty)
        #expect(AccessProbe.fullDiskAccess(fx.env) == .unknown)
    }

    @Test func aReadableGuardedFolderIsGranted() throws {
        let fx = try AccessFixture()
        try fx.folder(safari)
        let report = AccessProbe.report(fx.env)
        #expect(report.result == .granted)
        #expect(report.folders.map(\.access) == [.absent, .readable, .absent, .absent])
        #expect(report.stillGuarded.isEmpty)
    }

    @Test(.enabled(if: AccessFixture.canLockFolders))
    func everyPresentFolderRefusingIsMissing() throws {
        let fx = try AccessFixture()
        try fx.lockedFolder(mail)
        try fx.lockedFolder(safari)
        try fx.lockedFolder(messages)
        let report = AccessProbe.report(fx.env)
        #expect(report.result == .missing)
        #expect(report.folders.map(\.access) == [.denied, .denied, .denied, .absent])
        #expect(report.stillGuarded.isEmpty)
        #expect(AccessProbe.fullDiskAccess(fx.env) == .missing)
    }

    @Test(.enabled(if: AccessFixture.canLockFolders))
    func oneRefusalAmongAbsentFoldersIsMissing() throws {
        let fx = try AccessFixture()
        try fx.lockedFolder(messages)
        #expect(AccessProbe.fullDiskAccess(fx.env) == .missing)
    }

    @Test(.enabled(if: AccessFixture.canLockFolders))
    func aGrantForSomeFoldersNamesTheOnesStillGuarded() throws {
        let fx = try AccessFixture()
        try fx.lockedFolder(mail)
        try fx.folder(safari)
        try fx.lockedFolder(messages)
        let report = AccessProbe.report(fx.env)
        #expect(report.result == .granted)
        #expect(report.stillGuarded == ["Mail", "Messages"])
    }

    @Test(.enabled(if: AccessFixture.canLockFolders))
    func thePermissionsDatabaseNeverCountsAsStillGuarded() throws {
        let fx = try AccessFixture()
        try fx.folder(mail)
        try fx.lockedFolder(permissions)
        let report = AccessProbe.report(fx.env)
        #expect(report.result == .granted)
        #expect(report.stillGuarded.isEmpty)
    }

    @Test func aFileOrALinkInAFoldersPlaceProvesNothing() throws {
        let fx = try AccessFixture()
        let elsewhere = try fx.folder("~/Elsewhere")
        try fx.file(mail)
        try fx.link(safari, to: elsewhere)
        let report = AccessProbe.report(fx.env)
        #expect(report.folders.map(\.access) == [.unclear, .unclear, .absent, .absent])
        #expect(report.result == .unknown)
    }

    @Test(.enabled(if: AccessFixture.canLockFolders))
    func aLinkToAReadableFolderDoesNotHideARefusal() throws {
        let fx = try AccessFixture()
        let elsewhere = try fx.folder("~/Elsewhere")
        try fx.link(mail, to: elsewhere)
        try fx.lockedFolder(safari)
        #expect(AccessProbe.fullDiskAccess(fx.env) == .missing)
    }

    @Test(.enabled(if: AccessFixture.canLockFolders))
    func theProbeLeavesTheFoldersAsTheyWere() throws {
        let fx = try AccessFixture()
        let open = try fx.folder(mail)
        try fx.file("~/Library/Mail/V10/message.emlx")
        let locked = try fx.lockedFolder(safari)
        let before = try FileManager.default.attributesOfItem(atPath: open.path)
        _ = AccessProbe.report(fx.env)
        let after = try FileManager.default.attributesOfItem(atPath: open.path)
        #expect(before[.modificationDate] as? Date == after[.modificationDate] as? Date)
        #expect(FileManager.default.fileExists(atPath: open.appendingPathComponent("V10/message.emlx").path))
        let mode = try FileManager.default.attributesOfItem(atPath: locked.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o000)
    }

    // MARK: - One folder

    @Test func checkTellsTheCasesApart() throws {
        let fx = try AccessFixture()
        let folder = try fx.folder("~/Library/Containers")
        let file = try fx.file("~/Library/notes.txt")
        let link = try fx.link("~/Library/Linked", to: folder)
        #expect(AccessProbe.check(folder) == .readable)
        #expect(AccessProbe.check(file) == .unclear)
        #expect(AccessProbe.check(link) == .unclear)
        #expect(AccessProbe.check(fx.env.expand("~/Library/Nothing")) == .absent)
        #expect(AccessProbe.canRead(folder))
        #expect(!AccessProbe.canRead(file))
        #expect(!AccessProbe.canRead(link))
        #expect(!AccessProbe.canRead(fx.env.expand("~/Library/Nothing")))
        #expect(!AccessProbe.isRefused(fx.env.expand("~/Library/Nothing")))
    }

    @Test(.enabled(if: AccessFixture.canLockFolders))
    func aLockedFolderIsRefusedAndSoIsWhatLiesBehindIt() throws {
        let fx = try AccessFixture()
        try fx.folder("~/Library/Guarded/Inside")
        let locked = try fx.lockedFolder("~/Library/Guarded")
        #expect(AccessProbe.check(locked) == .denied)
        #expect(!AccessProbe.canRead(locked))
        #expect(AccessProbe.isRefused(locked))
        // Fail closed: what cannot be reached counts as refused, not as absent.
        #expect(AccessProbe.check(locked.appendingPathComponent("Inside")) == .denied)
    }

    // MARK: - The demo

    @Test func theDemoIsGrantedWithoutLookingAtTheDisk() {
        let env = SystemEnvironment.demo()
        #expect(AccessProbe.fullDiskAccess(env) == .granted)
        let report = AccessProbe.report(env)
        #expect(report == AccessProbe.Report.demo())
        #expect(report.folders.count == AccessProbe.guardedFolders.count)
        #expect(report.folders.allSatisfy { $0.access == .readable })
    }

    @Test func theGuardedFoldersAreTheOnesMacOSKeepsAppsOutOf() {
        #expect(AccessProbe.guardedFolders.map(\.path) == [
            "~/Library/Mail", "~/Library/Safari", "~/Library/Messages", "~/Library/Application Support/com.apple.TCC",
        ])
    }

    @Test func theReportSurvivesARoundTripThroughJSON() throws {
        let report = AccessProbe.Report(
            result: .granted,
            folders: [AccessProbe.Folder(path: "~/Library/Mail", name: "Mail", access: .denied)],
            stillGuarded: ["Mail"])
        let data = try JSONEncoder().encode(report)
        #expect(try JSONDecoder().decode(AccessProbe.Report.self, from: data) == report)
    }
}
