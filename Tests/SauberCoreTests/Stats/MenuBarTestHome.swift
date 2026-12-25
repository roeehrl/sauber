import Foundation
import Synchronization
@testable import SauberCore

/// A home folder of fixtures in a temporary directory, for the menu bar and command-line
/// tests. Everything it makes is below its own folder, and `remove()` takes it away again.
struct MenuBarTestHome {
    /// The folder that stands in for "/".
    let root: URL
    /// The folder that stands in for the user's home.
    let home: URL
    /// The one context of this home. Its log and settings are kept in memory, so a test
    /// that asks what was logged must ask the context the work was done with: this one.
    let context: AppContext

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-menubar-tests-\(UUID().uuidString)")
        home = root.appendingPathComponent("Users/tester")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        context = AppContext.fixture(home: home, root: root)
    }

    func url(_ path: String) -> URL {
        home.appendingPathComponent(path)
    }

    /// Writes a file of `bytes` bytes at a path below home, making the folders on the way.
    @discardableResult
    func file(_ path: String, bytes: Int = 64 * 1024) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: url)
        return url
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: url(path).path)
    }

    /// Removes the fixtures. Only ever the temporary folder this value made.
    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

/// Collects values from closures that may be called from any thread.
final class MenuBarTestBox<Value: Sendable>: Sendable {
    private let values: Mutex<[Value]>

    init(_ values: [Value] = []) {
        self.values = Mutex(values)
    }

    func add(_ value: Value) {
        values.withLock { $0.append(value) }
    }

    var all: [Value] {
        values.withLock { $0 }
    }

    /// Takes the oldest value out. There must be one.
    func takeFirst() -> Value {
        values.withLock { $0.removeFirst() }
    }
}
