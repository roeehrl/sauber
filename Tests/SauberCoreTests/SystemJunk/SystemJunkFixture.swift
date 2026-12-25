import Foundation
@testable import SauberCore

/// A stand-in Mac in a temporary folder: a root with a home folder inside it. Tests fill it
/// with logs and caches, point the scanner at it, and remove it when they are done.
struct SystemJunkFixture: Sendable {
    /// The size of a file that is big enough to get a row of its own.
    static let big = 11_000_000

    let base: URL
    let root: URL
    let home: URL

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-junk-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
        root = base.appendingPathComponent("root", isDirectory: true)
        home = root.appendingPathComponent("Users/me", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    /// Removes the whole stand-in Mac.
    func remove() {
        try? FileManager.default.removeItem(at: base)
    }

    /// "~/Library/Logs" is below the fixture's home, "/Applications" below its root.
    func url(_ path: String) -> URL {
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))) }
        return root.appendingPathComponent(String(path.drop { $0 == "/" }))
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes a file of `bytes` bytes that was last changed `daysOld` days ago, and gives the
    /// folders it is in the same date.
    @discardableResult
    func file(_ path: String, bytes: Int = 4_096, daysOld: Double = 3) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: url)
        let date = Date().addingTimeInterval(-daysOld * 86_400)
        var place = url
        while place.path != base.path, place.path != home.path, place.path != root.path {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: place.path)
            place.deleteLastPathComponent()
        }
        return url
    }

    /// Installs a stand-in app in /Applications. `updaterFolder` is what an Electron app
    /// names as its download folder in `app-update.yml`.
    func app(_ name: String, bundleID: String, updaterFolder: String? = nil) throws {
        let contents = try folder("/Applications/\(name).app/Contents")
        let info: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleName": name]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        if let updaterFolder {
            let resources = contents.appendingPathComponent("Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            try "provider: github\nupdaterCacheDirName: \(updaterFolder)\n"
                .write(to: resources.appendingPathComponent("app-update.yml"), atomically: true, encoding: .utf8)
        }
    }

    /// A folder with one executable shell script in it, to stand in for a system tool.
    func tool(_ name: String, script: String) throws -> URL {
        let bin = try folder("/fake-bin")
        let exe = bin.appendingPathComponent(name)
        try "#!/bin/sh\n\(script)\n".write(to: exe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        return bin
    }

    func context(running: Set<String> = [], tools: [URL] = []) -> AppContext {
        AppContext.fixture(home: home, root: root, running: running, tools: tools)
    }

    /// The same stand-in Mac with a root helper of the test's making.
    func context(helper: any PrivilegedHelper) -> AppContext {
        let env = SystemEnvironment.fixture(home: home, root: root)
        return AppContext(
            env: env, paths: AppPaths(support: home.appendingPathComponent("Library/Application Support/Sauber")),
            settings: SettingsStore(file: nil), log: ActivityLog(directory: nil), journal: TrashJournal(file: nil),
            helper: helper, moveToTrash: CleanEngine.fixtureTrash(home: home))
    }

    func exists(_ path: String) -> Bool {
        FSScan.exists(url(path))
    }

    /// The names of what a folder holds.
    func contents(_ path: String) -> [String] {
        FSScan.children(url(path)).map(\.lastPathComponent).sorted()
    }
}

extension SystemJunkKind {
    func row(_ title: String) -> SystemJunkItem? {
        items.first { $0.title == title }
    }
}

extension SystemJunkItem {
    /// The row's paths as the app shows them, relative to the fixture's home.
    func shownPaths(_ env: SystemEnvironment) -> [String] {
        paths.map { env.display($0) }.sorted()
    }
}
