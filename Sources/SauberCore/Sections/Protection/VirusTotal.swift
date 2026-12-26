import CryptoKit
import Foundation
import Security
import Synchronization

/// What VirusTotal knows about a file, looked up by its SHA-256. Only the hash is sent: the
/// file never leaves the Mac.
public struct VirusTotalVerdict: Sendable, Codable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case malicious, suspicious, clean
        /// VirusTotal has never seen a file with this hash.
        case unknown
        /// The lookup did not work: no network, a bad key, the rate limit.
        case failed
    }

    public var kind: Kind
    public var malicious: Int
    public var suspicious: Int
    /// How many scanners gave an opinion.
    public var engines: Int
    /// The verdict in a sentence.
    public var note: String

    /// VirusTotal turned the key down, so asking again with it is pointless.
    /// Kept apart from the note, which is in the language of the day it was written.
    public var keyRefused: Bool { kind == .failed && refused == true }
    private var refused: Bool?

    /// The verdict of a lookup that VirusTotal turned down for its key.
    static var keyRefusal: VirusTotalVerdict {
        var verdict = VirusTotalVerdict(kind: .failed, note: L("VirusTotal did not accept the API key"))
        verdict.refused = true
        return verdict
    }

    public init(kind: Kind, malicious: Int = 0, suspicious: Int = 0, engines: Int = 0, note: String) {
        self.kind = kind
        self.malicious = malicious
        self.suspicious = suspicious
        self.engines = engines
        self.note = note
    }

    public var tone: Attention.Tone {
        switch kind {
        case .malicious: .red
        case .suspicious: .amber
        case .clean: .accent
        case .unknown, .failed: .neutral
        }
    }
}

public struct VirusTotalResponse: Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// Fetches VirusTotal's report for a hash. A protocol so tests need no network.
public protocol VirusTotalFetching: Sendable {
    func report(sha256: String, apiKey: String) async throws -> VirusTotalResponse
}

/// The real fetcher: one GET to VirusTotal's public API, with the user's own key.
public struct URLSessionVirusTotalFetcher: VirusTotalFetching {
    public init() {}

    public func report(sha256: String, apiKey: String) async throws -> VirusTotalResponse {
        // The hash is the only thing that goes into the address.
        guard VirusTotalClient.isSHA256(sha256), let url = URL(string: "https://www.virustotal.com/api/v3/files/\(sha256)") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(apiKey, forHTTPHeaderField: "x-apikey")
        request.setValue("application/json", forHTTPHeaderField: "accept")
        request.setValue("Sauber", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        return VirusTotalResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
    }
}

/// Looks hashes up, no faster than VirusTotal's public limit of four a minute.
public actor VirusTotalClient {
    public static let requestsPerMinute = 4

    private let fetcher: any VirusTotalFetching
    public nonisolated let apiKey: String
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async -> Void
    /// When the requests of the last minute were sent.
    private var sent: [Date] = []
    private var known: [String: VirusTotalVerdict] = [:]

    /// `now` and `sleep` are the clock; tests pass their own so they do not wait.
    public init(
        apiKey: String,
        fetcher: any VirusTotalFetching = URLSessionVirusTotalFetcher(),
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    ) {
        self.apiKey = apiKey
        self.fetcher = fetcher
        self.now = now
        self.sleep = sleep
    }

    /// The verdict for a file: hashes it here, then asks about the hash.
    public nonisolated func lookup(file: URL) async -> VirusTotalVerdict {
        guard let hash = try? FileHash.sha256(of: file) else {
            return VirusTotalVerdict(kind: .failed, note: L("Sauber could not read the file to hash it"))
        }
        return await lookup(sha256: hash)
    }

    public func lookup(sha256: String) async -> VirusTotalVerdict {
        let hash = sha256.lowercased()
        guard Self.isSHA256(hash) else { return VirusTotalVerdict(kind: .failed, note: L("That is not a SHA-256 hash")) }
        if let verdict = known[hash] { return verdict }
        await waitForTurn()
        if Task.isCancelled { return VirusTotalVerdict(kind: .failed, note: L("The lookup was stopped")) }
        let verdict: VirusTotalVerdict
        do {
            verdict = Self.verdict(from: try await fetcher.report(sha256: hash, apiKey: apiKey))
        } catch {
            verdict = VirusTotalVerdict(kind: .failed, note: L("VirusTotal could not be reached"))
        }
        if verdict.kind != .failed { known[hash] = verdict }
        return verdict
    }

    /// Waits until fewer than four requests were sent in the last minute, then takes a slot.
    private func waitForTurn() async {
        while !Task.isCancelled {
            let time = now()
            sent.removeAll { time.timeIntervalSince($0) >= 60 }
            if sent.count < Self.requestsPerMinute {
                sent.append(time)
                return
            }
            await sleep(max(60 - time.timeIntervalSince(sent[0]), 0.05))
        }
    }

    public static func isSHA256(_ text: String) -> Bool {
        text.count == 64 && text.allSatisfy { $0.isHexDigit }
    }

    /// Reads VirusTotal's answer: the counts under `data.attributes.last_analysis_stats`.
    public static func verdict(from response: VirusTotalResponse) -> VirusTotalVerdict {
        switch response.status {
        case 200:
            guard let root = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
                  let data = root["data"] as? [String: Any],
                  let attributes = data["attributes"] as? [String: Any],
                  let stats = attributes["last_analysis_stats"] as? [String: Any]
            else { return VirusTotalVerdict(kind: .failed, note: L("VirusTotal’s answer could not be read")) }
            func count(_ key: String) -> Int { (stats[key] as? NSNumber)?.intValue ?? 0 }
            let malicious = count("malicious"), suspicious = count("suspicious")
            let engines = malicious + suspicious + count("undetected") + count("harmless")
            if malicious > 0 {
                return VirusTotalVerdict(
                    kind: .malicious, malicious: malicious, suspicious: suspicious, engines: engines,
                    note: L("Flagged as malicious by \(String(malicious)) of \(engines) scanners on VirusTotal"))
            }
            if suspicious > 0 {
                return VirusTotalVerdict(
                    kind: .suspicious, suspicious: suspicious, engines: engines,
                    note: L("Marked suspicious by \(String(suspicious)) of \(engines) scanners on VirusTotal"))
            }
            return VirusTotalVerdict(kind: .clean, engines: engines, note: L("Not flagged by any of \(engines) scanners on VirusTotal"))
        case 404:
            return VirusTotalVerdict(kind: .unknown, note: L("VirusTotal has never seen this file"))
        case 401, 403:
            return VirusTotalVerdict.keyRefusal
        case 429:
            return VirusTotalVerdict(kind: .failed, note: L("VirusTotal’s limit for this key was reached. Try again later"))
        default:
            return VirusTotalVerdict(kind: .failed, note: L("VirusTotal answered with status \(String(response.status))"))
        }
    }
}

/// Hashes files without loading them whole.
public enum FileHash {
    public static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The file to hash for something Sauber flags: the file itself, or for an app the
    /// program inside it.
    public static func target(for url: URL) -> URL? {
        guard url.pathExtension == "app" else { return FSScan.isFolder(url) ? nil : url }
        return Bundle(url: url)?.executableURL
    }
}

// MARK: - The API key

public enum SecretError: Error, Sendable, CustomStringConvertible {
    case keychain(OSStatus)

    public var description: String {
        switch self {
        case .keychain(let status):
            L("The Keychain said: \((SecCopyErrorMessageString(status, nil) as String?) ?? L("error \(String(status))"))")
        }
    }
}

/// Somewhere to keep one secret.
public protocol SecretStoring: Sendable {
    func read() -> String?
    func save(_ secret: String) throws
    func remove() throws
}

/// The user's login Keychain. The key is never written to a settings file.
public struct KeychainSecret: SecretStoring {
    public let service: String
    public let account: String

    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func save(_ secret: String) throws {
        let data = Data(secret.utf8)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = data
            q[kSecAttrLabel as String] = "Sauber: VirusTotal API key"
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SecretError.keychain(status) }
    }

    public func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretError.keychain(status) }
    }
}

/// A secret kept in memory only: for the demo and for tests.
public final class MemorySecret: SecretStoring {
    private let value: Mutex<String?>

    public init(_ secret: String? = nil) {
        value = Mutex(secret)
    }

    public func read() -> String? { value.withLock { $0 } }
    public func save(_ secret: String) { value.withLock { $0 = secret } }
    public func remove() { value.withLock { $0 = nil } }
}

public enum VirusTotalKey {
    /// Where the user's VirusTotal key is kept: the Keychain on a real Mac, memory otherwise.
    public static func store(for context: AppContext) -> any SecretStoring {
        guard !context.isDemo, context.env.isRealRoot else { return MemorySecret() }
        return KeychainSecret(service: AppInfo.bundleID + ".virustotal", account: "api-key")
    }
}
