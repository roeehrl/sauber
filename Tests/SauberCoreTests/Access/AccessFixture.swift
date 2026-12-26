import Foundation
@testable import SauberCore

/// A stand-in disk in a temporary folder: `root` with a home folder inside it. Removed
/// again when the fixture goes away, locked folders included.
final class AccessFixture {
    let root: URL
    let home: URL
    let context: AppContext
    private var locked: [URL] = []

    init() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-access-\(UUID().uuidString)", isDirectory: true)
        root = base.standardizedFileURL
        home = root.appendingPathComponent("Users/tester", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        context = AppContext.fixture(home: home, root: root)
    }

    deinit {
        for url in locked {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        try? FileManager.default.removeItem(at: root)
    }

    var env: SystemEnvironment { context.env }

    /// Makes a folder at a path as rules write it ("~/Library/Mail", "/Volumes/Work").
    @discardableResult
    func folder(_ path: String) throws -> URL {
        let url = env.expand(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Makes a small file at a path as rules write it.
    @discardableResult
    func file(_ path: String) throws -> URL {
        let url = env.expand(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        return url
    }

    /// Makes a symlink at `path` that points at `target`.
    @discardableResult
    func link(_ path: String, to target: URL) throws -> URL {
        let url = env.expand(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        return url
    }

    /// Makes a folder nobody may open, the way macOS answers for a guarded folder.
    @discardableResult
    func lockedFolder(_ path: String) throws -> URL {
        let url = try folder(path)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        locked.append(url)
        return url
    }

    /// Permissions do not hold root back, so the tests that lock folders mean nothing there.
    static var canLockFolders: Bool { getuid() != 0 }
}
