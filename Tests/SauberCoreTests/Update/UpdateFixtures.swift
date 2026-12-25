import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import SauberCore

/// A folder of fixtures in the temporary directory, removed when the test is over.
final class TempFolder: Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sauber-update-tests-" + UUID().uuidString)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    /// A stand-in home folder inside it.
    var home: URL {
        let home = url.appendingPathComponent("home")
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }
}

/// A clock a test can move.
final class TestClock: Sendable {
    private let now: Mutex<Date>

    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        now = Mutex(start)
    }

    var date: Date { now.withLock { $0 } }

    func advance(hours: Double) {
        now.withLock { $0 = $0.addingTimeInterval(hours * 3600) }
    }
}

/// `AppContext.fixture(home:)` with a clock the test can move.
func fixtureContext(home: URL, clock: TestClock) -> AppContext {
    let env = SystemEnvironment(
        home: home, root: home.deletingLastPathComponent(), toolDirectories: [],
        runningBundleIDs: { [] }, now: { clock.date })
    return AppContext(
        env: env, paths: AppPaths(support: home.appendingPathComponent("Library/Application Support/Sauber")),
        settings: SettingsStore(file: nil), log: ActivityLog(directory: nil), journal: TrashJournal(file: nil),
        helper: UnavailableHelper(), moveToTrash: CleanEngine.fixtureTrash(home: home))
}

/// Stands in for GitHub: answers from a table of addresses, and remembers what it was asked.
final class FakeGitHub: UpdateTransport {
    private struct State {
        var routes: [String: UpdateResponse] = [:]
        var asked: [UpdateRequest] = []
        var offline = false
    }

    private let state = Mutex(State())

    func serve(_ address: String, status: Int = 200, _ body: Data = Data()) {
        state.withLock { $0.routes[address] = UpdateResponse(status: status, body: body) }
    }

    func setOffline(_ offline: Bool) {
        state.withLock { $0.offline = offline }
    }

    /// Every request made, in order.
    var asked: [UpdateRequest] { state.withLock { $0.asked } }

    func count(_ address: String) -> Int {
        asked.filter { $0.url.absoluteString == address }.count
    }

    private func answer(_ request: UpdateRequest) throws -> UpdateResponse {
        try state.withLock { state in
            state.asked.append(request)
            if state.offline { throw UpdateError.offline("The Internet connection appears to be offline.") }
            return state.routes[request.url.absoluteString] ?? UpdateResponse(status: 404)
        }
    }

    func fetch(_ request: UpdateRequest) async throws -> UpdateResponse {
        let response = try answer(request)
        guard Int64(response.body.count) <= request.limit else { throw UpdateError.tooLarge(request.url.lastPathComponent) }
        return response
    }

    func download(_ request: UpdateRequest, to file: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> Int {
        let response = try answer(request)
        guard response.status == 200 else { return response.status }
        guard Int64(response.body.count) <= request.limit else { throw UpdateError.tooLarge(request.url.lastPathComponent) }
        try response.body.write(to: file)
        progress(Int64(response.body.count))
        return 200
    }
}

/// A release as GitHub describes it, with the three files an update needs, signed with a
/// key made for the test.
struct SignedRelease {
    static let latest = "https://api.github.com/repos/\(AppInfo.repository)/releases/latest"
    static let repository = "https://api.github.com/repos/\(AppInfo.repository)"

    let key = P256.Signing.PrivateKey()
    let version: String
    /// What stands in for the disk image.
    var image = Data("a disk image".utf8)

    init(version: String = "1.5.0") {
        self.version = version
    }

    /// The public half as the build embeds it: base64 of the DER form.
    var publicKey: String { key.publicKey.derRepresentation.base64EncodedString() }
    var imageName: String { UpdateAssets.diskImage(version: version) }
    var checksums: Data { Data("\(Checksums.sha256(of: image))  \(imageName)\n".utf8) }

    func signature(of data: Data) throws -> Data {
        try key.signature(for: data).derRepresentation
    }

    func address(_ id: Int) -> String { "\(Self.repository)/releases/assets/\(id)" }

    var json: Data {
        let object: [String: Any] = [
            "tag_name": "v\(version)",
            "html_url": "https://github.com/\(AppInfo.repository)/releases/tag/v\(version)",
            "body": "## Changes\n- Developer finds Bun and Bazel caches.\n- **Faster** scans of `node_modules`.\n",
            "published_at": "2026-12-23T10:00:00Z",
            "draft": false,
            "assets": [
                ["name": imageName, "url": address(1), "browser_download_url": "https://github.com/dl/\(imageName)", "size": image.count],
                ["name": UpdateAssets.checksums, "url": address(2), "browser_download_url": "https://github.com/dl/checksums.txt", "size": 80],
                ["name": UpdateAssets.signature, "url": address(3), "browser_download_url": "https://github.com/dl/checksums.txt.sig", "size": 71],
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    /// Puts the release and its files on the stand-in GitHub.
    func publish(on github: FakeGitHub) throws {
        github.serve(Self.latest, json)
        github.serve(address(1), image)
        github.serve(address(2), checksums)
        github.serve(address(3), try signature(of: checksums))
    }
}

/// Makes a folder that looks like Sauber.app in one version.
func makeApp(at url: URL, version: String, bundleID: String = AppInfo.bundleID) throws {
    let contents = url.appendingPathComponent("Contents")
    try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
    let info: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": version]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: contents.appendingPathComponent("Info.plist"))
    try Data("Sauber \(version)".utf8).write(to: contents.appendingPathComponent("MacOS/Sauber"))
}

/// The version of the app folder at `url`, or nil when nothing is there.
func appVersion(at url: URL) -> String? {
    let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
    return info?["CFBundleShortVersionString"] as? String
}

/// Collects what an install reports.
final class EventLog: Sendable {
    private let events = Mutex<[UpdateEvent]>([])

    func add(_ event: UpdateEvent) {
        events.withLock { $0.append(event) }
    }

    var all: [UpdateEvent] { events.withLock { $0 } }

    /// The last thing said about each check.
    func state(of step: UpdateCheckStep) -> UpdateCheckState {
        for case .check(step, let state) in all.reversed() { return state }
        return .waiting
    }
}

/// Counts calls, from any thread.
final class Counter: Sendable {
    private let value = Mutex(0)

    /// Adds one and returns the new count.
    func next() -> Int {
        value.withLock { $0 += 1; return $0 }
    }

    var count: Int { value.withLock { $0 } }
}

/// Remembers which stand-in system steps ran, or what a command printed, in order.
final class StepLog: Sendable {
    private let steps = Mutex<[String]>([])

    func add(_ step: String) {
        steps.withLock { $0.append(step) }
    }

    var all: [String] { steps.withLock { $0 } }
}
