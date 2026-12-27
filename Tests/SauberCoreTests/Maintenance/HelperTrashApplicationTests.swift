import Foundation
import Testing
@testable import SauberCore

/// The helper moving an app of the administrator to the Trash of the user who asks, on a
/// made-up disk. The tests run as an ordinary user, so "handing the app over" hands it to
/// the account that already has it; what is tested is every check and every step around it.
@Suite struct HelperTrashApplicationTests {
    private let me = getuid()

    private func executor(_ fx: MaintenanceFixture, home: String? = "/Users/tester") -> HelperExecutor {
        let me = self.me
        return HelperExecutor(
            root: fx.root, userExists: { $0 == me }, isAdministrator: { $0 == me },
            volumeSpace: { (1_000, 5_000) }, daemonOwner: me,
            account: { uid in uid == me ? home.map { ($0, getgid()) } : nil })
    }

    private func app(_ fx: MaintenanceFixture, _ path: String, id: String = "com.vendor.editor") throws {
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": "Editor"], format: .xml, options: 0)
        try fx.folder(path + "/Contents/MacOS")
        try plist.write(to: fx.root.appendingPathComponent(path + "/Contents/Info.plist"))
        try fx.file(path + "/Contents/MacOS/Editor", bytes: 40_000)
    }

    @Test func theAppGoesToTheAskersTrashAndNothingElseMoves() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try app(fx, "/Applications/Editor.app")
        try app(fx, "/Applications/Other.app", id: "com.vendor.other")
        try fx.folder("/Users/tester/.Trash")

        let reply = executor(fx).execute(.trashApplication(path: "/Applications/Editor.app", uid: me), callerUID: me)
        #expect(reply.ok, "\(reply.output)")
        #expect(reply.output == "/Users/tester/.Trash/Editor.app")
        #expect(reply.bytes >= 40_000)
        #expect(!fx.exists("/Applications/Editor.app"))
        #expect(fx.exists("/Users/tester/.Trash/Editor.app/Contents/MacOS/Editor"))
        #expect(fx.exists("/Applications/Other.app/Contents/Info.plist"))
        // The folder it was held in on the way is gone again.
        let left = try FileManager.default.contentsOfDirectory(atPath: fx.root.appendingPathComponent("Applications").path)
        #expect(left == ["Other.app"])
    }

    @Test func anAppInAFolderOfApplicationsGoesToo() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try app(fx, "/Applications/Suite/Editor.app")
        try fx.folder("/Users/tester/.Trash")
        let reply = executor(fx).execute(.trashApplication(path: "/Applications/Suite/Editor.app", uid: me), callerUID: me)
        #expect(reply.ok, "\(reply.output)")
        #expect(fx.exists("/Users/tester/.Trash/Editor.app/Contents/Info.plist"))
        #expect(fx.exists("/Applications/Suite"))
    }

    @Test func aNameTheTrashHasAlreadyGetsANumber() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try app(fx, "/Applications/Editor.app")
        try fx.file("/Users/tester/.Trash/Editor.app/old.bin")
        let reply = executor(fx).execute(.trashApplication(path: "/Applications/Editor.app", uid: me), callerUID: me)
        #expect(reply.ok, "\(reply.output)")
        #expect(reply.output == "/Users/tester/.Trash/Editor 2.app")
        #expect(fx.exists("/Users/tester/.Trash/Editor.app/old.bin"), "what was in the Trash is not written over")
        #expect(fx.exists("/Users/tester/.Trash/Editor 2.app/Contents/Info.plist"))
    }

    @Test func aProgramThatRanAsItsOwnerLosesThatRight() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try app(fx, "/Applications/Editor.app")
        let tool = fx.root.appendingPathComponent("Applications/Editor.app/Contents/MacOS/Editor").path
        #expect(chmod(tool, 0o4755) == 0)
        try fx.folder("/Users/tester/.Trash")
        let reply = executor(fx).execute(.trashApplication(path: "/Applications/Editor.app", uid: me), callerUID: me)
        #expect(reply.ok, "\(reply.output)")
        var st = stat()
        #expect(lstat(fx.root.appendingPathComponent("Users/tester/.Trash/Editor.app/Contents/MacOS/Editor").path, &st) == 0)
        #expect(st.st_mode & (S_ISUID | S_ISGID) == 0)
        #expect(st.st_mode & 0o777 == 0o755)
    }

    @Test func aLinkInsideTheAppIsMovedAsALinkAndNotFollowed() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try app(fx, "/Applications/Editor.app")
        try fx.file("/Users/tester/Documents/thesis.txt")
        try fx.link("/Applications/Editor.app/Contents/docs", to: "/Users/tester/Documents")
        try fx.folder("/Users/tester/.Trash")
        let reply = executor(fx).execute(.trashApplication(path: "/Applications/Editor.app", uid: me), callerUID: me)
        #expect(reply.ok, "\(reply.output)")
        #expect(fx.exists("/Users/tester/Documents/thesis.txt"))
        var st = stat()
        #expect(lstat(fx.root.appendingPathComponent("Users/tester/.Trash/Editor.app/Contents/docs").path, &st) == 0)
        #expect((st.st_mode & S_IFMT) == S_IFLNK)
    }

    @Test func whatIsNotAnAppInApplicationsIsRefused() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try app(fx, "/Applications/Editor.app")
        try app(fx, "/Applications/Editor.app/Contents/Helpers/Inner.app", id: "com.vendor.inner")
        try app(fx, "/Applications/Sauber.app", id: AppInfo.bundleID)
        try app(fx, "/Users/tester/Applications/Mine.app")
        try fx.folder("/Applications/Empty.app")
        try fx.file("/Applications/File.app")
        try fx.folder("/Applications/Real.app/Contents")
        try fx.link("/Applications/Link.app", to: "/Applications/Editor.app")
        try fx.folder("/Applications/a/b/c")
        try app(fx, "/Applications/a/b/c/Deep.app")
        try fx.folder("/Users/tester/.Trash")
        let run = executor(fx)
        let refused = [
            "Applications/Editor.app", "/Applications/../Applications/Editor.app", "/Applications/Editor.app/",
            "/Applications/Editor", "/Applications/.app", "/Applications",
            "/Applications/Editor.app/Contents/Helpers/Inner.app", "/Applications/Sauber.app",
            "/Users/tester/Applications/Mine.app", "/Applications/Empty.app", "/Applications/File.app",
            "/Applications/Real.app", "/Applications/Link.app", "/Applications/Missing.app",
            "/Applications/a/b/c/Deep.app", "/System/Applications/Mail.app", "/Applications/Editor.app\n",
        ]
        for path in refused {
            let reply = run.execute(.trashApplication(path: path, uid: me), callerUID: me)
            #expect(!reply.ok && reply.output.hasPrefix("Refused: "), "\(path): \(reply.output)")
        }
        #expect(fx.exists("/Applications/Editor.app/Contents/Helpers/Inner.app/Contents/Info.plist"))
        #expect(fx.exists("/Applications/Sauber.app/Contents/Info.plist"))
        let trash = try FileManager.default.contentsOfDirectory(atPath: fx.root.appendingPathComponent("Users/tester/.Trash").path)
        #expect(trash.isEmpty)
    }

    @Test func onlyTheAskersOwnTrashIsUsed() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try app(fx, "/Applications/Editor.app")
        try fx.folder("/Users/tester/.Trash")
        let run = executor(fx)
        // Another account's number, a system account, and a caller who is not the user named.
        for (uid, caller) in [(me + 1, me), (UInt32(0), me), (me, me + 1), (me, UInt32(0))] {
            let reply = run.execute(.trashApplication(path: "/Applications/Editor.app", uid: uid), callerUID: caller)
            #expect(!reply.ok, "\(uid) for \(caller): \(reply.output)")
        }
        #expect(fx.exists("/Applications/Editor.app/Contents/Info.plist"))
    }

    @Test func withoutATrashOrWithALinkForOneTheAppStays() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try app(fx, "/Applications/Editor.app")
        // No Trash at all.
        var reply = executor(fx).execute(.trashApplication(path: "/Applications/Editor.app", uid: me), callerUID: me)
        #expect(!reply.ok && reply.output.contains("has no Trash"), "\(reply.output)")
        // A link where the Trash should be.
        try fx.folder("/Users/tester/Elsewhere")
        try fx.link("/Users/tester/.Trash", to: "/Users/tester/Elsewhere")
        reply = executor(fx).execute(.trashApplication(path: "/Applications/Editor.app", uid: me), callerUID: me)
        #expect(!reply.ok && reply.output.contains("has no Trash"), "\(reply.output)")
        // No such account.
        reply = executor(fx, home: nil).execute(.trashApplication(path: "/Applications/Editor.app", uid: me), callerUID: me)
        #expect(!reply.ok)
        #expect(fx.exists("/Applications/Editor.app/Contents/MacOS/Editor"))
        let left = try FileManager.default.contentsOfDirectory(atPath: fx.root.appendingPathComponent("Applications").path)
        #expect(left == ["Editor.app"], "no holding folder is left behind")
    }
}
