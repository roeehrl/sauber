import Foundation
@testable import SauberCore

/// A stand-in disk in a temporary folder: `root` plays "/", `home` a user's home folder.
struct MaintenanceFixture {
    let root: URL
    let home: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("sauber-maintenance-\(UUID().uuidString)")
        home = root.appendingPathComponent("Users/tester")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    /// "/Library/Caches/x" as a place below the stand-in root.
    func url(_ path: String) -> URL {
        root.appendingPathComponent(String(path.drop { $0 == "/" }))
    }

    func exists(_ path: String) -> Bool {
        FSScan.exists(url(path))
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let folder = url(path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A file of `bytes` bytes that was last changed `days` days ago.
    @discardableResult
    func file(_ path: String, bytes: Int = 8192, daysOld days: Double = 0) throws -> URL {
        let file = url(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: file)
        if days > 0 {
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: file.path)
        }
        return file
    }

    /// A symlink at `path` that points to `target` (both below the stand-in root).
    func link(_ path: String, to target: String) throws {
        let link = url(path)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url(target))
    }

    /// A stand-in for a command-line tool: a shell script that notes its arguments in
    /// "/calls-<name>" and then runs `body`.
    @discardableResult
    func tool(_ path: String, body: String = "", status: Int = 0) throws -> URL {
        let tool = url(path)
        try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        let calls = url("/calls-" + tool.lastPathComponent).path
        let script = "#!/bin/sh\necho \"$@\" >> '\(calls)'\n\(body)\nexit \(status)\n"
        try script.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return tool
    }

    /// The argument lists a stand-in tool was started with, one per run.
    func calls(_ name: String) -> [String] {
        guard let text = try? String(contentsOf: url("/calls-" + name), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    var env: SystemEnvironment {
        .fixture(home: home, root: root)
    }

    /// A context on the stand-in disk with a helper of the test's choosing.
    func context(helper: any PrivilegedHelper, tools: [URL] = []) -> AppContext {
        AppContext(
            env: .fixture(home: home, root: root, tools: tools),
            paths: AppPaths(support: home.appendingPathComponent("Library/Application Support/Sauber")),
            settings: SettingsStore(file: nil), log: ActivityLog(directory: nil), journal: TrashJournal(file: nil),
            helper: helper, moveToTrash: CleanEngine.fixtureTrash(home: home))
    }
}

/// A helper that answers from a closure and remembers what it was asked.
actor MaintenanceFakeHelper: PrivilegedHelper {
    private var state: HelperStatus
    private let helperVersion: String?
    private let answer: @Sendable (HelperTask) throws -> HelperReply
    private(set) var asked: [HelperTask] = []
    private(set) var installs = 0
    private(set) var uninstalls = 0

    init(
        status: HelperStatus = .installed, version: String? = "1.0.0",
        answer: @escaping @Sendable (HelperTask) throws -> HelperReply = { _ in HelperReply(ok: true) }
    ) {
        self.state = status
        self.helperVersion = version
        self.answer = answer
    }

    func status() async -> HelperStatus { state }
    func version() async -> String? { helperVersion }

    func install() async throws {
        installs += 1
        state = .installed
    }

    func uninstall() async throws {
        uninstalls += 1
        state = .notInstalled
    }

    func run(_ task: HelperTask) async throws -> HelperReply {
        asked.append(task)
        return try answer(task)
    }
}
