import Foundation
import SQLite3
@testable import SauberCore

/// A stand-in Mac in a temporary folder: `base` plays the root of the disk and `base/home`
/// the home folder. Everything a test creates lives below `base`.
struct ProtectionFixture {
    let base: URL
    let home: URL
    let context: AppContext

    init(running: Set<String> = [], tools: [URL] = []) throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("sauber-protection-\(UUID().uuidString)")
        try self.init(base: base, running: running, tools: tools)
    }

    private init(base: URL, running: Set<String>, tools: [URL]) throws {
        self.base = base
        home = base.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        context = AppContext.fixture(home: home, root: base, running: running, tools: tools)
    }

    /// The same folders seen by a system with other apps running or other tools installed.
    func with(running: Set<String> = [], tools: [URL] = []) throws -> ProtectionFixture {
        try ProtectionFixture(base: base, running: running, tools: tools)
    }

    var env: SystemEnvironment { context.env }

    /// "~/x" is below the home folder, "/x" below the stand-in root.
    func url(_ path: String) -> URL { env.expand(path) }

    @discardableResult
    func write(_ path: String, _ content: String = "some data that takes up room on disk") throws -> URL {
        try write(path, Data(content.utf8))
    }

    @discardableResult
    func write(_ path: String, _ data: Data) throws -> URL {
        let file = url(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let dir = url(path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func exists(_ path: String) -> Bool { FSScan.exists(url(path)) }

    /// A property list file, as macOS writes them.
    func writePlist(_ path: String, _ value: [String: Any]) throws {
        try write(path, PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0))
    }

    /// A small SQLite database with one table of URLs, like a browser's history.
    func writeHistory(_ path: String, create: String, insert: String, urls: [String]) throws {
        let file = url(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, create, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        for u in urls {
            let statement = insert.replacingOccurrences(of: "?", with: "'\(u)'")
            guard sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    /// A shell script that stands in for a command-line tool. Returns the folder it is in.
    func tool(_ name: String, script: String) throws -> URL {
        let dir = base.appendingPathComponent("tools")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(name)
        try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return dir
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: base)
    }
}

/// A signature checker that answers from a table instead of the Security framework.
struct StubSignatureChecker: CodeSignatureChecking {
    var kinds: [String: AppSignature.Kind] = [:]
    var fallback: AppSignature.Kind = .notarized

    func check(_ app: URL) -> AppSignature {
        let name = app.deletingPathExtension().lastPathComponent
        let kind = kinds[name] ?? fallback
        return AppSignature(path: app.path, name: name, kind: kind, problem: kind.fails ? "No valid signature" : nil)
    }
}

extension ProtectionProbes {
    /// Probes that touch nothing outside the fixture.
    static func stub(
        signatures: any CodeSignatureChecking = StubSignatureChecker(),
        log: Data? = nil,
        protections: [SystemProtection] = SystemProtection.Kind.allCases.map { SystemProtection($0, .on) },
        wifi: [String]? = nil
    ) -> ProtectionProbes {
        ProtectionProbes(signatures: signatures, remediatorLog: { _ in log }, protections: { protections }, wifi: { wifi })
    }
}

/// One line of `log show --style ndjson`, as the Remediator's scanners write them.
func remediatorLogLine(date: Date, process: String, message: String, category: String = "XPEvent.structured") -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
    let object: [String: Any] = [
        "timestamp": f.string(from: date), "eventMessage": message, "subsystem": "com.apple.XProtectFramework.PluginAPI",
        "category": category, "processImagePath": "/Library/Apple/System/Library/CoreServices/XProtect.app/Contents/MacOS/\(process)",
        "messageType": "Info", "eventType": "logEvent",
    ]
    let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    return String(decoding: data, as: UTF8.self)
}
