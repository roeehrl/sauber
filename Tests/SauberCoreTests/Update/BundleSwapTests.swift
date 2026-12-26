import Foundation
import Synchronization
import Testing
@testable import SauberCore

/// How the new app gets in place: in one step, or on a volume that cannot do that with two
/// renames and a way back when the second one fails.
@Suite struct BundleSwapTests {
    private let folder: TempFolder
    private let installed: URL
    private let staged: URL
    private let aside: URL

    init() throws {
        folder = try TempFolder()
        let applications = folder.url.appendingPathComponent("Applications")
        let work = applications.appendingPathComponent(".sauber-update-test")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        installed = applications.appendingPathComponent("Sauber.app")
        staged = work.appendingPathComponent("Sauber.app")
        aside = work.appendingPathComponent("previous.app")
        try makeApp(at: installed, version: "1.4.2")
        try makeApp(at: staged, version: "1.5.0")
    }

    /// A volume where two things cannot change places in one step.
    private let notSupported: BundleSwap.Exchange = { _, _ in throw POSIXError(.ENOTSUP) }

    @Test func theTwoAppsChangePlacesInOneStep() throws {
        let noRename: BundleSwap.Rename = { _, _ in Issue.record("one step is enough") }
        try BundleSwap.swap(installed: installed, staged: staged, aside: aside, rename: noRename)
        #expect(appVersion(at: installed) == "1.5.0")
        #expect(appVersion(at: staged) == "1.4.2", "the old app is in the work folder, to be cleared away")
        #expect(!FSScan.exists(aside))
    }

    @Test func anExchangeThatIsRefusedChangesNothing() throws {
        let noRename: BundleSwap.Rename = { _, _ in Issue.record("what macOS refuses is not tried another way") }
        #expect(throws: UpdateError.self) {
            try BundleSwap.swap(
                installed: installed, staged: staged, aside: aside, exchange: { _, _ in throw POSIXError(.EPERM) }, rename: noRename)
        }
        #expect(appVersion(at: installed) == "1.4.2")
        #expect(appVersion(at: staged) == "1.5.0")
    }

    @Test func putsTheNewAppInPlaceAndTheOldOneAside() throws {
        try BundleSwap.swap(installed: installed, staged: staged, aside: aside, exchange: notSupported)
        #expect(appVersion(at: installed) == "1.5.0")
        #expect(appVersion(at: aside) == "1.4.2")
        #expect(!FSScan.exists(staged))
    }

    @Test func putsTheOldAppBackWhenTheSecondRenameFails() throws {
        let calls = Counter()
        let failingSecond: BundleSwap.Rename = { from, to in
            if calls.next() == 2 { throw POSIXError(.EACCES) }
            try BundleSwap.posixRename(from, to)
        }
        #expect(throws: UpdateError.self) {
            try BundleSwap.swap(installed: installed, staged: staged, aside: aside, exchange: notSupported, rename: failingSecond)
        }
        #expect(calls.count == 3, "aside, the failed move in, and the move back")
        #expect(appVersion(at: installed) == "1.4.2", "the version that was there is back")
        #expect(appVersion(at: staged) == "1.5.0", "the new app is still in the work folder, to be cleared away")
        #expect(!FSScan.exists(aside))
    }

    @Test func theErrorSaysTheOldVersionIsBack() {
        let calls = Counter()
        let failingSecond: BundleSwap.Rename = { from, to in
            if calls.next() == 2 { throw POSIXError(.EACCES) }
            try BundleSwap.posixRename(from, to)
        }
        do {
            try BundleSwap.swap(installed: installed, staged: staged, aside: aside, exchange: notSupported, rename: failingSecond)
            Issue.record("the swap must fail")
        } catch let error as UpdateError {
            guard case .swapFailed = error else {
                Issue.record("unexpected error: \(error)")
                return
            }
            #expect(error.description.contains("back where it was"))
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    @Test func changesNothingWhenTheOldAppCannotBeMovedAside() {
        let refusing: BundleSwap.Rename = { _, _ in throw POSIXError(.EPERM) }
        #expect(throws: UpdateError.self) {
            try BundleSwap.swap(installed: installed, staged: staged, aside: aside, exchange: notSupported, rename: refusing)
        }
        #expect(appVersion(at: installed) == "1.4.2")
        #expect(appVersion(at: staged) == "1.5.0")
        #expect(!FSScan.exists(aside))
    }

    @Test func saysWhereTheOldAppIsWhenItCannotBeMovedBack() {
        let calls = Counter()
        let onlyFirst: BundleSwap.Rename = { from, to in
            if calls.next() > 1 { throw POSIXError(.EIO) }
            try BundleSwap.posixRename(from, to)
        }
        do {
            try BundleSwap.swap(installed: installed, staged: staged, aside: aside, exchange: notSupported, rename: onlyFirst)
            Issue.record("the swap must fail")
        } catch {
            #expect(UpdateError.text(error).contains(aside.path), "the user is told where the old app went")
        }
        #expect(appVersion(at: aside) == "1.4.2", "the old app is intact")
    }

    @Test func aRealRenameNeverOverwritesAnApp() throws {
        // If something is already where the old app should go, the first rename fails
        // (a folder with contents cannot be replaced) and nothing is lost.
        try makeApp(at: aside, version: "1.3.0")
        #expect(throws: UpdateError.self) {
            try BundleSwap.swap(installed: installed, staged: staged, aside: aside, exchange: notSupported)
        }
        #expect(appVersion(at: installed) == "1.4.2")
        #expect(appVersion(at: aside) == "1.3.0")
    }
}
