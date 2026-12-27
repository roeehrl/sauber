import Foundation
@testable import SauberCore

/// A stand-in Mac in a temporary folder: a home folder, a root and a folder of stand-in
/// command-line tools. Everything a Developer test reads or removes lives in here.
final class DeveloperFixture {
    let base: URL
    let root: URL
    let home: URL
    let tools: URL

    init() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-developer-" + UUID().uuidString).standardizedFileURL
        root = base.appendingPathComponent("root")
        home = root.appendingPathComponent("Users/you")
        tools = base.appendingPathComponent("tools")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: base)
    }

    func context(running: Set<String> = [], settings: (inout SauberSettings) -> Void = { _ in }) -> AppContext {
        let context = AppContext.fixture(home: home, root: root, running: running, tools: [tools])
        context.settings.update(settings)
        return context
    }

    /// The same Mac with an external drive: everything below "/Volumes/<name>" of the
    /// stand-in root passes for another disk than the one the home folder is on.
    func contextWithDrives(settings: (inout SauberSettings) -> Void = { _ in }) -> AppContext {
        var env = SystemEnvironment.fixture(home: home, root: root, tools: [tools])
        let volumes = root.appendingPathComponent("Volumes").path + "/"
        env.volume = { path, device in path.hasPrefix(volumes) ? device &+ 1 : device }
        let context = AppContext(
            env: env, paths: AppPaths(support: home.appendingPathComponent("Library/Application Support/Sauber")),
            settings: SettingsStore(file: nil), log: ActivityLog(directory: nil), journal: TrashJournal(file: nil),
            helper: UnavailableHelper(), moveToTrash: CleanEngine.fixtureTrash(home: home))
        context.settings.update(settings)
        return context
    }

    /// A path below the stand-in root: "/Volumes/Drive/x".
    func systemURL(_ path: String) -> URL {
        root.appendingPathComponent(String(path.dropFirst()))
    }

    /// A file below the stand-in root. Its folders are made as needed.
    @discardableResult
    func systemFile(_ path: String, bytes: Int = 8192) throws -> URL {
        let url = systemURL(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: url)
        return url
    }

    /// A path below the home folder.
    func url(_ path: String) -> URL {
        home.appendingPathComponent(path)
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A file of `bytes` bytes below the home folder. Its folders are made as needed.
    @discardableResult
    func file(_ path: String, bytes: Int = 8192, text: String? = nil) throws -> URL {
        let url = url(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = text.map { Data($0.utf8) } ?? Data(repeating: 0x5A, count: bytes)
        try data.write(to: url)
        return url
    }

    /// A folder below the root that stands in for "/", such as "/Applications/Xcode.app".
    func systemFolder(_ path: String) throws {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(String(path.dropFirst())), withIntermediateDirectories: true)
    }

    /// Makes a folder and everything in it look last changed `days` ago.
    func age(_ path: String, days: Int) throws {
        let top = url(path)
        let date = Date().addingTimeInterval(-Double(days) * 86_400)
        var all = [top]
        if let walker = FileManager.default.enumerator(at: top, includingPropertiesForKeys: nil) {
            for case let item as URL in walker { all.append(item) }
        }
        // Deepest first, so setting a date never touches a folder that was already set.
        for item in all.reversed() {
            try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: item.path)
        }
    }

    /// A stand-in tool: a shell script in the tools folder. `$LOG` in the script is a file
    /// the test can read afterwards to see how the tool was called.
    func tool(_ name: String, _ script: String) throws {
        let url = tools.appendingPathComponent(name)
        let text = "#!/bin/sh\nLOG='\(log(name).path)'\n" + script + "\n"
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func log(_ name: String) -> URL {
        base.appendingPathComponent(name + ".log")
    }

    /// The lines a stand-in tool wrote to its log.
    func calls(_ name: String) -> [String] {
        ((try? String(contentsOf: log(name), encoding: .utf8)) ?? "")
            .split(whereSeparator: \.isNewline).map(String.init)
    }

    func exists(_ path: String) -> Bool {
        FSScan.exists(url(path))
    }

    func children(_ path: String) -> [String] {
        FSScan.children(url(path)).map(\.lastPathComponent).sorted()
    }
}

/// Hands out a different answer each time it is asked, for a list of running programs
/// that changes while a clean is under way.
actor Answers<Value: Sendable> {
    private var values: [Value]

    init(_ values: [Value]) {
        self.values = values
    }

    /// The next answer. The last one is repeated once the list runs out.
    func next() -> Value {
        values.count > 1 ? values.removeFirst() : values[0]
    }
}
