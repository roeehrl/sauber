import Foundation
import Testing
@testable import SauberCore

@Suite struct HelperValidationTests {
    // MARK: - Labels

    @Test func labelsOfOtherVendorsPass() throws {
        try HelperValidator.checkLabel("com.tailscale.tailscaled")
        try HelperValidator.checkLabel("dev.codonic.oarbank.oarbankd.update")
        try HelperValidator.checkLabel("homebrew.mxcl.postgresql_17")
        try HelperValidator.checkLabel("actions-runner.1")
    }

    @Test func labelsWithOtherCharactersAreRefused() {
        for label in ["", "com.vendor app", "com.vendor/app", "com.vendor;rm", "../etc", "com.vendor.app\n", "-x", ".hidden",
                      "com.vendor.$(id)", "système.app", String(repeating: "a", count: 256)] {
            #expect(throws: HelperRejection.badLabel(label)) { try HelperValidator.checkLabel(label) }
        }
    }

    @Test func applesLabelsAreRefused() {
        for label in ["com.apple.mDNSResponder", "com.apple", "COM.APPLE.Finder", "com.Apple.x"] {
            #expect(throws: HelperRejection.appleLabel(label)) { try HelperValidator.checkLabel(label) }
        }
    }

    @Test func saubersOwnLabelsAreRefused() {
        for label in [AppInfo.bundleID, AppInfo.helperLabel, AppInfo.scheduleLabel, AppInfo.helperLabel.uppercased()] {
            #expect(throws: HelperRejection.ownLabel(label)) { try HelperValidator.checkLabel(label) }
        }
    }

    @Test func aLabelThatOnlyStartsLikeApplesPasses() throws {
        try HelperValidator.checkLabel("com.applesauce.daemon")
        try HelperValidator.checkLabel("io.github.roeehrl.sauberkraut")
    }

    // MARK: - Users

    /// A stand-in Mac on which 501 is the only administrator.
    private func validator(existing: Set<UInt32> = [501], root: URL = URL(fileURLWithPath: "/nonexistent")) -> HelperValidator {
        HelperValidator(root: root, userExists: { existing.contains($0) }, isAdministrator: { $0 == 501 })
    }

    private static let everyTask: [HelperTask] = [
        .thinLocalSnapshots, .listLocalSnapshots, .flushDNSCache, .reindexSpotlight, .verifyStartupDisk,
        .resetHomePermissions(uid: 502), .dumpBackgroundItems, .setSystemDaemon(label: "com.vendor.daemon", enabled: false),
        .measureSystemJunk, .cleanSystemJunk, .removeSystemLeftover(path: "/Library/Caches/com.vendor.app"),
    ]

    @Test func onlyAnAdministratorIsHelped() {
        let v = validator(existing: [501, 502])
        for task in Self.everyTask {
            // A standard user, and a caller nobody can name.
            #expect(throws: HelperRejection.notAdministrator, "\(task)") { try v.check(task, callerUID: 502) }
            #expect(throws: HelperRejection.notAdministrator, "\(task)") { try v.check(task, callerUID: nil) }
        }
    }

    @Test func rootNeedsNoGroup() throws {
        let nobody = HelperValidator(isAdministrator: { _ in false })
        try nobody.checkCaller(0)
        #expect(throws: HelperRejection.notAdministrator) { try nobody.checkCaller(501) }
    }

    @Test func anAccountThatDoesNotExistIsNoAdministrator() {
        #expect(!AdministratorGroup.contains(4_000_000_001))
    }

    @Test func theCallersOwnAccountPasses() throws {
        try validator(existing: [501]).checkUser(501, callerUID: 501)
    }

    @Test func systemAccountsAreRefused() {
        let v = validator(existing: [0, 1, 499])
        for uid: UInt32 in [0, 1, 499] {
            #expect(throws: HelperRejection.systemUser(uid)) { try v.checkUser(uid, callerUID: uid) }
        }
    }

    @Test func anAccountThatDoesNotExistIsRefused() {
        #expect(throws: HelperRejection.unknownUser(777)) {
            try validator(existing: [501]).checkUser(777, callerUID: 777)
        }
    }

    @Test func anotherUsersAccountIsRefused() {
        let v = validator(existing: [501, 502])
        #expect(throws: HelperRejection.otherUser(502)) { try v.checkUser(502, callerUID: 501) }
        #expect(throws: HelperRejection.otherUser(501)) { try v.checkUser(501, callerUID: nil) }
        #expect(throws: HelperRejection.otherUser(501)) { try v.checkUser(501, callerUID: 0) }
    }

    @Test func theTaskCheckAppliesTheUserRule() {
        let v = validator(existing: [501])
        #expect(throws: HelperRejection.systemUser(0)) { try v.check(.resetHomePermissions(uid: 0), callerUID: 501) }
        #expect(throws: HelperRejection.appleLabel("com.apple.x")) {
            try v.check(.setSystemDaemon(label: "com.apple.x", enabled: false), callerUID: 501)
        }
    }

    @Test func tasksWithoutArgumentsPass() throws {
        let v = validator()
        for task: HelperTask in [.thinLocalSnapshots, .listLocalSnapshots, .flushDNSCache, .reindexSpotlight,
                                 .verifyStartupDisk, .dumpBackgroundItems, .measureSystemJunk, .cleanSystemJunk] {
            try v.check(task, callerUID: 501)
        }
    }

    // MARK: - macOS's own daemons

    private func systemDaemon(_ fx: MaintenanceFixture, _ name: String, label: String) throws {
        let file = try fx.folder("/System/Library/LaunchDaemons").appendingPathComponent(name)
        try PropertyListSerialization.data(fromPropertyList: ["Label": label], format: .binary, options: 0).write(to: file)
    }

    @Test func aSystemDaemonWithoutApplesNameIsRefused() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try systemDaemon(fx, "com.apple.thing.plist", label: "com.apple.thing")
        // As on a real Mac: the file is named for something else than the label inside it.
        try systemDaemon(fx, "ssh.plist", label: "com.openssh.sshd")
        let v = validator(root: fx.root)
        for label in ["com.openssh.sshd", "com.OpenSSH.sshd"] {
            for on in [true, false] {
                #expect(throws: HelperRejection.appleLabel(label)) {
                    try v.check(.setSystemDaemon(label: label, enabled: on), callerUID: 501)
                }
            }
        }
        // A daemon that no file in /Library/LaunchDaemons defines still passes: apps can
        // register theirs from inside the app.
        try v.check(.setSystemDaemon(label: "com.vendor.daemon", enabled: false), callerUID: 501)
    }

    @Test func withoutTheSystemsLabelsNoDaemonIsSwitched() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        let v = validator(root: fx.root)
        let task = HelperTask.setSystemDaemon(label: "com.vendor.daemon", enabled: false)
        #expect(throws: HelperRejection.systemLabelsUnreadable) { try v.check(task, callerUID: 501) }
        // There, but empty: that cannot be right either.
        try fx.folder("/System/Library/LaunchDaemons")
        #expect(throws: HelperRejection.systemLabelsUnreadable) { try v.check(task, callerUID: 501) }
        // One file that cannot be read may be the one that has the label.
        try systemDaemon(fx, "com.apple.thing.plist", label: "com.apple.thing")
        try fx.link("/System/Library/LaunchDaemons/other.plist", to: "/nowhere")
        #expect(throws: HelperRejection.systemLabelsUnreadable) { try v.check(task, callerUID: 501) }
    }

    // MARK: - Leftover paths, as text

    @Test func aLeftoverInEachAllowedFolderPasses() throws {
        for folder in HelperValidator.leftoverFolders {
            let place = try HelperValidator.checkLeftoverPath(folder + "/com.vendor.app")
            #expect(place == HelperValidator.LeftoverPlace(folder: folder, name: "com.vendor.app"))
        }
        let plist = try HelperValidator.checkLeftoverPath("/Library/LaunchDaemons/com.vendor.app.helper.plist")
        #expect(plist.name == "com.vendor.app.helper.plist")
    }

    @Test func aPathThatIsNotFullIsRefused() {
        for path in ["Library/Caches/com.vendor.app", "~/Library/Caches/com.vendor.app", ""] {
            #expect(throws: HelperRejection.notAbsolute(path)) { try HelperValidator.checkLeftoverPath(path) }
        }
    }

    @Test func aPathThatIsNotPlainIsRefused() {
        for path in [
            "/Library/Caches/../Caches/com.vendor.app", "/Library/Caches/..", "/Library/./Caches/com.vendor.app",
            "/Library//Caches/com.vendor.app", "/Library/Caches/com.vendor.app/", "/Library/Caches/com.vendor.app\n",
            "/Library/Caches/com.vendor.\u{0}app", "/",
        ] {
            #expect(throws: HelperRejection.traversal(path)) { try HelperValidator.checkLeftoverPath(path) }
        }
    }

    @Test func aPathOutsideTheAllowedFoldersIsRefused() {
        for path in [
            "/Library", "/Library/com.vendor.app", "/Library/Frameworks/com.vendor.app",
            "/Library/Caches/com.vendor.app/inner.file.name", "/Library/Application Support/Vendor/com.vendor.app",
            "/Users/tester/Library/Caches/com.vendor.app", "/System/Library/Caches/com.vendor.app",
            "/library/caches/com.vendor.app", "/private/Library/Caches/com.vendor.app", "/etc/com.vendor.app",
        ] {
            #expect(throws: HelperRejection.notInAllowedFolder(path)) { try HelperValidator.checkLeftoverPath(path) }
        }
    }

    @Test func aNameThatIsNotAnIdentifierIsRefused() {
        for name in ["Vendor", "com.vendor", "Some App", "com..app", "com.vendor.app name", "1.2.3", "c.vendor.app",
                     ".com.vendor.app", "com.vendor.app.", "com.vendor.*", "plist"] {
            let path = "/Library/Application Support/" + name
            #expect(throws: HelperRejection.notBundleIdentifier(path)) { try HelperValidator.checkLeftoverPath(path) }
        }
    }

    @Test func applesFilesAreRefused() {
        for path in ["/Library/Caches/com.apple.iconservices.store", "/Library/Preferences/com.apple.loginwindow.plist",
                     "/Library/LaunchDaemons/COM.APPLE.thing.plist"] {
            #expect(throws: HelperRejection.applePath(path)) { try HelperValidator.checkLeftoverPath(path) }
        }
    }

    @Test func saubersOwnFilesAreRefused() {
        for path in ["/Library/LaunchDaemons/\(AppInfo.helperLabel).plist", "/Library/Application Support/\(AppInfo.bundleID).data"] {
            #expect(throws: HelperRejection.ownPath(path)) { try HelperValidator.checkLeftoverPath(path) }
        }
    }

    @Test func identifiersAreRecognised() {
        #expect(HelperValidator.looksLikeBundleIdentifier("com.vendor.app"))
        #expect(HelperValidator.looksLikeBundleIdentifier("at.obdev.LittleSnitch.plist"))
        #expect(HelperValidator.looksLikeBundleIdentifier("org.gimp.gimp-2_10"))
        #expect(!HelperValidator.looksLikeBundleIdentifier("vendor.plist"))
        #expect(!HelperValidator.looksLikeBundleIdentifier("com.vendor.plist"))
        #expect(!HelperValidator.looksLikeBundleIdentifier(String(repeating: "a.", count: 150) + "b"))
    }

    // MARK: - Leftover paths, on the disk

    private func place(_ name: String = "com.vendor.app") -> HelperValidator.LeftoverPlace {
        HelperValidator.LeftoverPlace(folder: "/Library/Caches", name: name)
    }

    @Test func aRealFileOrFolderPasses() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Library/Caches/com.vendor.app/data")
        try fx.file("/Library/Caches/com.vendor.file.plist")
        let v = validator(root: fx.root)
        _ = try v.openLeftover(place())
        _ = try v.openLeftover(place("com.vendor.file.plist"))
        try v.check(.removeSystemLeftover(path: "/Library/Caches/com.vendor.app"), callerUID: 501)
    }

    @Test func somethingThatIsNotThereIsRefused() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.folder("/Library/Caches")
        #expect(throws: HelperRejection.missing("/Library/Caches/com.vendor.app")) {
            _ = try validator(root: fx.root).openLeftover(place())
        }
    }

    @Test func aLinkIsRefused() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Users/tester/Documents/thesis.txt")
        try fx.link("/Library/Caches/com.vendor.app", to: "/Users/tester/Documents")
        #expect(throws: HelperRejection.symlink("/Library/Caches/com.vendor.app")) {
            _ = try validator(root: fx.root).openLeftover(place())
        }
        #expect(throws: HelperRejection.symlink("/Library/Caches/com.vendor.app")) {
            try validator(root: fx.root).check(.removeSystemLeftover(path: "/Library/Caches/com.vendor.app"), callerUID: 501)
        }
    }

    @Test func aFolderThatIsReallyALinkIsRefused() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.file("/Users/tester/Elsewhere/com.vendor.app/data")
        try fx.link("/Library/Caches", to: "/Users/tester/Elsewhere")
        #expect(throws: HelperRejection.folderNotReal("/Library/Caches")) {
            _ = try validator(root: fx.root).openLeftover(place())
        }
    }

    @Test func aMissingFolderIsRefused() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        #expect(throws: HelperRejection.folderNotReal("/Library/Caches")) {
            _ = try validator(root: fx.root).openLeftover(place())
        }
    }

    @Test func somethingThatIsNeitherFileNorFolderIsRefused() throws {
        let fx = try MaintenanceFixture()
        defer { fx.cleanUp() }
        try fx.folder("/Library/Caches")
        #expect(mkfifo(fx.url("/Library/Caches/com.vendor.app").path, 0o644) == 0)
        #expect(throws: HelperRejection.notFileOrFolder("/Library/Caches/com.vendor.app")) {
            _ = try validator(root: fx.root).openLeftover(place())
        }
    }
}
