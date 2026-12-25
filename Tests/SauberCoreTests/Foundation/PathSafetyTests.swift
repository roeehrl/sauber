import Foundation
import Testing
@testable import SauberCore

@Suite struct PathSafetyTests {
    @Test func aCacheFolderMayBeRemoved() throws {
        let h = try TestHome()
        defer { h.remove() }
        let cache = try h.folder("Library/Caches/com.example.app")
        let safety = PathSafety(env: h.env)
        #expect(safety.isSafe(cache, method: .delete))
        #expect(safety.isSafe(cache, method: .deleteContents))
    }

    @Test func theHomeFolderAndItsTopLevelFoldersAreRefused() throws {
        let h = try TestHome()
        defer { h.remove() }
        let safety = PathSafety(env: h.env)
        try h.folder("Documents")
        try h.folder("Library/Application Support")
        #expect(!safety.isSafe(h.home, method: .delete))
        #expect(!safety.isSafe(h.url("Documents"), method: .delete))
        #expect(!safety.isSafe(h.url("Documents"), method: .trash))
        #expect(!safety.isSafe(h.url("Documents"), method: .deleteContents))
        #expect(!safety.isSafe(h.url("Library"), method: .deleteContents))
        #expect(!safety.isSafe(h.url("Library/Application Support"), method: .delete))
        #expect(!safety.isSafe(h.url("Library/Application Support"), method: .deleteContents))
    }

    @Test func aFileDirectlyInHomeMayGoToTheTrash() throws {
        let h = try TestHome()
        defer { h.remove() }
        let file = try h.file("big.iso")
        #expect(PathSafety(env: h.env).isSafe(file, method: .trash))
    }

    @Test func onlyCachesAndLogsMayBeEmptiedWhole() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.folder("Library/Caches")
        try h.folder("Library/Logs")
        let safety = PathSafety(env: h.env)
        #expect(safety.isSafe(h.url("Library/Caches"), method: .deleteContents))
        #expect(safety.isSafe(h.url("Library/Logs"), method: .deleteContents))
        #expect(!safety.isSafe(h.url("Library/Caches"), method: .delete))
    }

    @Test func theTrashMayOnlyBeEmptied() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.folder(".Trash")
        let safety = PathSafety(env: h.env)
        #expect(safety.isSafe(h.url(".Trash"), method: .deleteContents))
        #expect(!safety.isSafe(h.url(".Trash"), method: .delete))
    }

    @Test(arguments: [
        "Library/Keychains/login.keychain-db", "Library/Mail/V10/x", "Library/Messages/chat.db",
        "Library/Mobile Documents/com~apple~CloudDocs/a.txt", ".ssh/id_ed25519", ".m2/repository/x",
        ".rustup/toolchains/stable", "Pictures/Photos Library.photoslibrary/database/x",
        "Library/Containers/com.apple.Notes/Data/Library/Notes/x", "VMs/dev.qcow2",
        "Library/Group Containers/group.com.apple.notes/x",
    ])
    func protectedPlacesAreRefused(path: String) throws {
        let h = try TestHome()
        defer { h.remove() }
        let file = try h.file(path)
        let safety = PathSafety(env: h.env)
        #expect(!safety.isSafe(file, method: .delete))
        #expect(!safety.isSafe(file, method: .trash))
    }

    @Test func cachesInsideAppleContainersAreAllowed() throws {
        let h = try TestHome()
        defer { h.remove() }
        let cache = try h.folder("Library/Containers/com.apple.Safari/Data/Library/Caches/WebKit")
        #expect(PathSafety(env: h.env).isSafe(cache, method: .delete))
    }

    @Test func pathsOutsideHomeAreRefused() throws {
        let h = try TestHome()
        defer { h.remove() }
        let outside = try h.file("/Library/Caches/com.example/x")
        let safety = PathSafety(env: h.env)
        #expect(!safety.isSafe(outside, method: .delete))
        #expect(!safety.isSafe(URL(fileURLWithPath: "/etc/hosts"), method: .delete))
        #expect(!safety.isSafe(URL(fileURLWithPath: "/"), method: .deleteContents))
    }

    @Test func onlyAppsInApplicationsMayBeTrashedOutsideHome() throws {
        let h = try TestHome()
        defer { h.remove() }
        let app = try h.folder("/Applications/Example.app")
        let notAnApp = try h.folder("/Applications/Folder")
        let safety = PathSafety(env: h.env)
        #expect(safety.isSafe(app, method: .trash))
        #expect(!safety.isSafe(app, method: .delete))
        #expect(!safety.isSafe(notAnApp, method: .trash))
        #expect(!safety.isSafe(h.url("/Applications"), method: .trash))
    }

    @Test func dotDotIsRefused() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.folder("Library/Caches/a")
        let sneaky = URL(fileURLWithPath: h.home.path + "/Library/Caches/a/../../../Documents")
        #expect(!PathSafety(env: h.env).isSafe(sneaky, method: .delete))
    }

    @Test func aLinkThatLeadsOutOfHomeIsNotFollowed() throws {
        let h = try TestHome()
        defer { h.remove() }
        let outside = try h.folder("/elsewhere/data")
        try h.file("/elsewhere/data/keep.txt")
        try h.folder("Library/Caches")
        let link = h.url("Library/Caches/link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let safety = PathSafety(env: h.env)
        // The link itself may go: removing it does not touch what it points to.
        #expect(safety.isSafe(link, method: .delete))
        // Something reached through the link is somewhere else, and is refused.
        #expect(!safety.isSafe(link.appendingPathComponent("keep.txt"), method: .delete))
    }

    @Test func caseDoesNotGetPastTheProtectedList() throws {
        let h = try TestHome()
        defer { h.remove() }
        try h.file("Library/Keychains/login.keychain-db")
        let safety = PathSafety(env: h.env)
        #expect(!safety.isSafe(h.url("library/keychains/x"), method: .delete))
        #expect(!safety.isSafe(h.url(".SSH/id_ed25519"), method: .delete))
    }

    @Test func aLinkToAProtectedPlaceIsNotFollowed() throws {
        let h = try TestHome()
        defer { h.remove() }
        let keys = try h.folder("Library/Keychains")
        try h.file("Library/Keychains/login.keychain-db")
        try h.folder("Library/Caches")
        let link = h.url("Library/Caches/innocent")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: keys)
        #expect(!PathSafety(env: h.env).isSafe(link.appendingPathComponent("login.keychain-db"), method: .delete))
    }
}
