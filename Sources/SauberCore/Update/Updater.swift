import Foundation

/// The newest release Sauber knows of, and when it asked.
public struct UpdateStatus: Sendable, Equatable {
    public var release: Release
    public var checkedAt: Date
    /// The version this copy of Sauber is.
    public var current: String

    public init(release: Release, checkedAt: Date, current: String) {
        self.release = release
        self.checkedAt = checkedAt
        self.current = current
    }

    /// Whether the release is newer than this copy.
    public var isNewer: Bool { UpdateVersion.isNewer(release.version, than: current) }
}

/// What the once-a-day check came back with.
public struct DailyCheck: Sendable, Equatable {
    /// The newest release known: just fetched, or remembered from an earlier check.
    public var status: UpdateStatus?
    /// Whether GitHub was asked just now.
    public var fetched: Bool
    /// Why GitHub could not be asked, if it could not. The daily check stays quiet about
    /// this; it is here so Settings can say what is missing (a token, say).
    public var problem: UpdateError?
}

/// An update this Mac installed: written down so the new version can say so once.
public struct InstalledUpdate: Sendable, Codable, Equatable {
    public var from: String
    public var to: String
    public var date: Date
    /// Whether the new version has shown "updated" already.
    public var seen: Bool
    /// Work folders that could not be removed afterwards, as paths. Empty when all is tidy.
    public var leftBehind: [String]

    public init(from: String, to: String, date: Date, seen: Bool = false, leftBehind: [String] = []) {
        self.from = from
        self.to = to
        self.date = date
        self.seen = seen
        self.leftBehind = leftBehind
    }
}

/// What the updater is built from. The defaults are the real thing; tests replace any of
/// them to run checks and whole installs on fixtures.
public struct UpdateParts: Sendable {
    public var transport: any UpdateTransport
    public var tokens: any TokenStoring
    public var system: UpdateSystem
    /// The release key built into this copy, or nil.
    public var publicKey: String?
    public var currentVersion: String
    /// The Sauber.app this code runs inside, or nil.
    public var bundle: URL?
    public var exchange: BundleSwap.Exchange
    public var rename: BundleSwap.Rename

    public init(
        transport: any UpdateTransport, tokens: any TokenStoring = MemoryTokenStore(), system: UpdateSystem = .unavailable,
        publicKey: String? = nil, currentVersion: String = AppInfo.version, bundle: URL? = nil,
        exchange: @escaping BundleSwap.Exchange = BundleSwap.posixExchange,
        rename: @escaping BundleSwap.Rename = BundleSwap.posixRename
    ) {
        self.transport = transport
        self.tokens = tokens
        self.system = system
        self.publicKey = publicKey
        self.currentVersion = currentVersion
        self.bundle = bundle
        self.exchange = exchange
        self.rename = rename
    }

    /// The real network, Keychain and system tools on the real Mac. Anywhere else (the
    /// demo, a test's stand-in system) nothing real is reachable: no network, no Keychain,
    /// no tools.
    public static func standard(for context: AppContext) -> UpdateParts {
        guard context.env.isRealRoot, !context.isDemo else {
            return UpdateParts(transport: NoNetwork())
        }
        return UpdateParts(
            transport: URLSessionTransport(), tokens: KeychainTokenStore(), system: .live,
            publicKey: AppInfo.releasePublicKey, currentVersion: AppInfo.version, bundle: AppInfo.appBundleURL)
    }
}

/// Stands in for the network where there must be none.
public struct NoNetwork: UpdateTransport {
    public init() {}

    public func fetch(_ request: UpdateRequest) async throws -> UpdateResponse {
        throw UpdateError.offline(L("the network is not used here"))
    }

    public func download(_ request: UpdateRequest, to file: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> Int {
        throw UpdateError.offline(L("the network is not used here"))
    }
}

/// Sauber's self-update: looks for a newer release, and replaces the app with it after
/// four checks. The install itself is in `Updater+Install.swift`.
public struct Updater: Sendable {
    public let context: AppContext
    public let parts: UpdateParts

    public init(context: AppContext, parts: UpdateParts? = nil) {
        self.context = context
        self.parts = parts ?? .standard(for: context)
    }

    /// How long a check's answer is good for.
    public static let checkInterval: TimeInterval = 24 * 60 * 60

    // MARK: - Looking for a release

    var client: ReleaseClient {
        let finder = GitHubToken(store: parts.tokens, env: context.env)
        return ReleaseClient(transport: parts.transport, token: { await finder.find()?.token })
    }

    /// A check the user asked for: always asks GitHub, whatever the daily check is set to,
    /// and throws when it cannot.
    public func checkNow() async throws -> UpdateStatus {
        let now = context.env.now()
        guard !context.isDemo else {
            return UpdateStatus(release: .demo(now: now), checkedAt: now, current: parts.currentVersion)
        }
        let release = try await client.latest()
        let status = UpdateStatus(release: release, checkedAt: now, current: parts.currentVersion)
        remember(status)
        return status
    }

    /// The check Sauber makes by itself: only when the user allowed it, and at most once
    /// in 24 hours; in between it answers from what it remembers. Quiet when GitHub cannot
    /// be reached. "GitHub said no" counts as the day's check too; being offline does not.
    public func dailyCheck() async -> DailyCheck {
        let remembered = cachedStatus()
        guard !context.isDemo, context.settings.value.updateCheck == .on else {
            return DailyCheck(status: remembered, fetched: false, problem: nil)
        }
        if let remembered {
            let age = context.env.now().timeIntervalSince(remembered.checkedAt)
            if age >= 0, age < Self.checkInterval {
                return DailyCheck(status: remembered, fetched: false, problem: nil)
            }
        }
        if let refused = readRecord()?.refused {
            let age = context.env.now().timeIntervalSince(refused.at)
            if age >= 0, age < Self.checkInterval {
                return DailyCheck(status: remembered, fetched: false, problem: refused.reason.error)
            }
        }
        do {
            return DailyCheck(status: try await checkNow(), fetched: true, problem: nil)
        } catch {
            remember(refusal: error)
            return DailyCheck(
                status: remembered, fetched: false,
                problem: (error as? UpdateError) ?? .offline(UpdateError.text(error)))
        }
    }

    /// The answer of the last check, from the state file.
    public func cachedStatus() -> UpdateStatus? {
        guard let record = readRecord(), let release = record.release, let at = record.at else { return nil }
        return UpdateStatus(release: release, checkedAt: at, current: parts.currentVersion)
    }

    private func readRecord() -> CheckRecord? {
        context.isDemo ? nil : read(checkFile)
    }

    private func remember(_ status: UpdateStatus) {
        write(CheckRecord(at: status.checkedAt, release: status.release), to: checkFile)
    }

    /// Notes that GitHub answered but showed no release, so the daily check does not ask
    /// again all day long. Keeps what an earlier check found.
    private func remember(refusal error: any Error) {
        guard let reason = CheckRecord.Reason(error) else { return }
        var record = readRecord() ?? CheckRecord()
        record.refused = CheckRecord.Refusal(at: context.env.now(), reason: reason)
        write(record, to: checkFile)
    }

    /// With another token GitHub may answer differently: the next daily check asks.
    private func forgetRefusal() {
        guard var record = readRecord(), record.refused != nil else { return }
        record.refused = nil
        write(record, to: checkFile)
    }

    // MARK: - The token

    /// Whether a GitHub token is stored in the Keychain.
    public var hasStoredToken: Bool { parts.tokens.read() != nil }

    /// Stores the token the user pasted. Throws if the text cannot be a token.
    public func storeToken(_ text: String) throws {
        guard !context.isDemo else { return }
        guard let token = GitHubToken.clean(text) else { throw UpdateError.notAToken }
        try parts.tokens.write(token)
        forgetRefusal()
    }

    public func removeToken() throws {
        guard !context.isDemo else { return }
        try parts.tokens.remove()
    }

    // MARK: - After an update

    /// The update that put this version here, the first time it is asked for after that
    /// update and never again.
    public func takeUnseenUpdate() -> InstalledUpdate? {
        guard !context.isDemo, var done: InstalledUpdate = read(historyFile),
              !done.seen, done.to == parts.currentVersion
        else { return nil }
        let unseen = done
        done.seen = true
        write(done, to: historyFile)
        return unseen
    }

    func recordInstalled(_ done: InstalledUpdate) {
        write(done, to: historyFile)
    }

    // MARK: - State files

    /// What the last checks came back with.
    private struct CheckRecord: Codable {
        /// The newest release found, and when.
        var at: Date?
        var release: Release?
        /// The last time GitHub answered without showing a release, if that came after.
        var refused: Refusal?

        struct Refusal: Codable {
            var at: Date
            var reason: Reason
        }

        /// The answers that will be the same an hour later. Anything else (no network, a
        /// GitHub outage) is worth another try and is not written down.
        enum Reason: String, Codable {
            case needsToken, tokenCannotSeeRepository, tokenRefused, noReleases

            init?(_ error: any Error) {
                switch error as? UpdateError {
                case .needsToken: self = .needsToken
                case .tokenCannotSeeRepository: self = .tokenCannotSeeRepository
                case .tokenRefused: self = .tokenRefused
                case .noReleases: self = .noReleases
                default: return nil
                }
            }

            var error: UpdateError {
                switch self {
                case .needsToken: .needsToken
                case .tokenCannotSeeRepository: .tokenCannotSeeRepository
                case .tokenRefused: .tokenRefused
                case .noReleases: .noReleases
                }
            }
        }
    }

    var checkFile: URL { context.paths.state.appendingPathComponent("update-check.json") }
    var historyFile: URL { context.paths.state.appendingPathComponent("last-update.json") }
    /// Downloads and what is left of work folders: Sauber's own, below its support folder.
    var updatesFolder: URL { context.paths.support.appendingPathComponent("updates") }

    private func read<T: Decodable>(_ file: URL) -> T? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    private func write<T: Encodable>(_ value: T, to file: URL) {
        guard !context.isDemo else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
