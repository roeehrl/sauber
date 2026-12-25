import Foundation
@testable import SauberCore

/// A stand-in for a Mac: a temporary folder with "Users/you" as the home folder and the
/// folder itself as the root of the disk. Removed when `remove()` is called.
struct TestHome {
    let root: URL
    let home: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-test-\(UUID().uuidString)")
        home = root.appendingPathComponent("Users/you")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    var context: AppContext { AppContext.fixture(home: home, root: root) }

    func context(running: Set<String> = [], tools: [URL] = []) -> AppContext {
        AppContext.fixture(home: home, root: root, running: running, tools: tools)
    }

    var env: SystemEnvironment { context.env }

    /// A path below home ("Library/Caches/x") or, with a leading slash, below the root.
    func url(_ path: String) -> URL {
        path.hasPrefix("/") ? root.appendingPathComponent(String(path.dropFirst())) : home.appendingPathComponent(path)
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let u = url(path)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Writes a file of `bytes` bytes, optionally with a modification date in the past.
    @discardableResult
    func file(_ path: String, bytes: Int = 4096, daysOld: Int? = nil) throws -> URL {
        let u = url(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: u)
        if let daysOld {
            let date = Date().addingTimeInterval(-Double(daysOld) * 86_400)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: u.path)
        }
        return u
    }

    /// A stand-in for a command-line tool.
    @discardableResult
    func script(_ path: String, _ body: String) throws -> URL {
        let u = try file(path)
        try "#!/bin/sh\n\(body)\n".write(to: u, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path)
        return u
    }

    func exists(_ path: String) -> Bool {
        FSScan.exists(url(path))
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
