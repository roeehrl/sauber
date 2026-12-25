import Foundation
@testable import SauberCore

/// A stand-in Mac in a temporary folder. `base` plays the root of the disk, so
/// "/Applications" is `base/Applications`, and `base/home` plays the home folder.
struct AppsFixture {
    let base: URL
    let home: URL

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-apps-\(UUID().uuidString)").standardizedFileURL
        home = base.appendingPathComponent("home")
        for folder in ["Applications/Utilities", "home/Applications", "home/Library"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
    }

    /// Removes the fixture. Tests delete only what they made.
    func remove() {
        try? FileManager.default.removeItem(at: base)
    }

    func context(running: Set<String> = []) -> AppContext {
        AppContext.fixture(home: home, root: base, running: running)
    }

    /// A context whose helper tool is whatever the test passes in.
    func context(helper: any PrivilegedHelper) -> AppContext {
        AppContext(
            env: .fixture(home: home, root: base),
            paths: AppPaths(support: home.appendingPathComponent("Library/Application Support/Sauber")),
            settings: SettingsStore(file: nil), log: ActivityLog(directory: nil), journal: TrashJournal(file: nil),
            helper: helper)
    }

    // MARK: - Building things

    /// An app bundle with an Info.plist and a small executable. `folder` is relative to
    /// the root: "Applications", "Applications/Utilities" or "home/Applications".
    @discardableResult
    func app(
        _ name: String, id: String?, version: String = "1.0", build: String = "1", folder: String = "Applications",
        store: Bool = false, feed: String? = nil
    ) throws -> URL {
        let url = base.appendingPathComponent(folder).appendingPathComponent(name + ".app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        if let id {
            var plist: [String: Any] = [
                "CFBundleIdentifier": id, "CFBundleName": name, "CFBundleShortVersionString": version,
                "CFBundleVersion": build,
            ]
            if let feed { plist["SUFeedURL"] = feed }
            try write(plist: plist, to: url.appendingPathComponent("Contents/Info.plist"))
        }
        try Data(count: 8192).write(to: url.appendingPathComponent("Contents/MacOS/\(name)"))
        if store {
            let receipt = url.appendingPathComponent("Contents/_MASReceipt")
            try FileManager.default.createDirectory(at: receipt, withIntermediateDirectories: true)
            try Data(count: 64).write(to: receipt.appendingPathComponent("receipt"))
        }
        return url
    }

    /// A file below the home folder, with the folders on the way to it.
    @discardableResult
    func file(_ path: String, bytes: Int = 4096) throws -> URL {
        try make(home.appendingPathComponent(path), bytes: bytes)
    }

    /// A file below the root of the stand-in disk: "Library/Caches/com.foo.app/data".
    @discardableResult
    func systemFile(_ path: String, bytes: Int = 4096) throws -> URL {
        try make(base.appendingPathComponent(path), bytes: bytes)
    }

    private func make(_ url: URL, bytes: Int) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
        return url
    }

    /// A property list below the home folder: a launch agent, a preference file.
    @discardableResult
    func plist(_ path: String, _ contents: [String: Any]) throws -> URL {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(plist: contents, to: url)
        return url
    }

    func write(plist: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url)
    }

    /// Makes something below the home folder, and everything in it, look as if it was
    /// last changed `days` ago.
    func age(_ path: String, days: Int) throws {
        let url = home.appendingPathComponent(path)
        let date = Date().addingTimeInterval(-Double(days) * 86_400)
        var all = [url]
        if let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) {
            for case let child as URL in walker { all.append(child) }
        }
        // Children first, so setting a child's date cannot touch its folder's afterwards.
        for item in all.reversed() {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: item.path)
        }
    }

    func exists(_ path: String) -> Bool {
        FSScan.exists(home.appendingPathComponent(path))
    }

    /// A clean on fixtures moves them to the real Trash. This takes them out again, so a
    /// test leaves nothing behind.
    func emptyTrashed(_ context: AppContext) async {
        for item in await context.journal.restorable() {
            try? FileManager.default.removeItem(atPath: item.trashed)
        }
    }
}

/// Collects what a test's stand-ins were asked to do.
actor Recorder<Value: Sendable> {
    private(set) var values: [Value] = []

    func add(_ value: Value) {
        values.append(value)
    }
}

/// A helper tool that says it is installed, does nothing, and notes what it was asked.
struct RecordingHelper: PrivilegedHelper {
    let asked = Recorder<HelperTask>()

    func status() async -> HelperStatus { .installed }
    func version() async -> String? { "1.0" }
    func install() async throws {}
    func uninstall() async throws {}
    func run(_ task: HelperTask) async throws -> HelperReply {
        await asked.add(task)
        return HelperReply(ok: true)
    }
}
