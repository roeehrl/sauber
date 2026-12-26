import Darwin
import Foundation
@testable import SauberCore

/// A stand-in disk in a temporary directory: `root` plays "/", `home` a home folder in it.
/// Everything is removed again when the fixture goes away.
final class DiskMapFixture {
    let root: URL
    let home: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        root = base.appendingPathComponent("sauber-diskmap-\(UUID().uuidString)")
        home = root.appendingPathComponent("Users/tester")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit {
        // Folders a test locked have to be opened again before they can be removed.
        if let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let url as URL in all { chmod(url.path, 0o755) }
        }
        try? FileManager.default.removeItem(at: root)
    }

    /// A context whose home is the fixture's. Large files start at 32 KB here, so tests do
    /// not have to write gigabytes.
    func context(_ change: (inout SauberSettings) -> Void = { _ in }) -> AppContext {
        let context = AppContext.fixture(home: home, root: root)
        context.settings.update { settings in
            settings.largeFileMinimumBytes = 32_768
            change(&settings)
        }
        return context
    }

    func url(_ path: String) -> URL {
        home.appendingPathComponent(path)
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A file of `bytes` bytes below home. Folders on the way are made as needed.
    @discardableResult
    func file(_ path: String, bytes: Int = 4096) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: url)
        return url
    }

    @discardableResult
    func text(_ path: String, _ contents: String) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Makes a file or a folder, and everything in it, look as if it was last opened and
    /// changed `days` days ago.
    func age(_ path: String, days: Double) {
        let start = url(path)
        var all = [start]
        if let inside = FileManager.default.enumerator(at: start, includingPropertiesForKeys: nil) {
            for case let url as URL in inside { all.append(url) }
        }
        let then = Date().addingTimeInterval(-days * 86_400).timeIntervalSince1970
        let stamp = timeval(tv_sec: Int(then), tv_usec: 0)
        // Deepest first, so that touching a folder's contents cannot undo the folder's date.
        for url in all.reversed() {
            var times = [stamp, stamp]
            lutimes(url.path, &times)
        }
    }

    /// Every file and folder below home with its size and the time it last changed: what a
    /// scan must leave exactly as it was.
    func inventory() -> [String] {
        var lines: [String] = []
        FSScan.walk(home) { e in
            lines.append("\(e.path) \(e.bytes) \(e.modified.timeIntervalSince1970)")
            return .proceed
        }
        return lines.sorted()
    }
}

extension DiskMapNode {
    /// The node for a path below this one, however deep it is listed.
    func node(atPath path: String) -> DiskMapNode? {
        trail(toPath: path).flatMap { node(at: $0) }
    }

    /// Every node of the tree, this one included.
    var everyNode: [DiskMapNode] {
        [self] + children.flatMap(\.everyNode)
    }
}
