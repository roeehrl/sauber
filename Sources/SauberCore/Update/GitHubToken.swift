import Foundation
import Security
import Synchronization

/// A Keychain call that failed.
public struct KeychainError: Error, Sendable, Equatable, CustomStringConvertible {
    public let status: OSStatus

    public var description: String {
        let message = SecCopyErrorMessageString(status, nil) as String?
        let said = message ?? L("error \(String(status))")
        return L("The Keychain answered: \(said)")
    }
}

/// Where the GitHub token is kept. The real one is the Keychain; tests keep it in memory.
public protocol TokenStoring: Sendable {
    func read() -> String?
    func write(_ token: String) throws
    func remove() throws
}

/// One password in the user's login Keychain, under Sauber's own service name.
public struct KeychainTokenStore: TokenStoring {
    public static let service = AppInfo.bundleID + ".github-token"

    public let service: String
    public let account: String

    public init(service: String = KeychainTokenStore.service, account: String = "github") {
        self.service = service
        self.account = account
    }

    private var item: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func read() -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else {
            return nil
        }
        return GitHubToken.clean(String(decoding: data, as: UTF8.self))
    }

    public func write(_ token: String) throws {
        let data = Data(token.utf8)
        var status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var new = item
            new[kSecValueData as String] = data
            new[kSecAttrLabel as String] = "Sauber: GitHub token for update checks"
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func remove() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

/// A token kept in memory only: for tests, the demo, and anything that is not the real Mac.
public final class MemoryTokenStore: TokenStoring {
    private let token: Mutex<String?>

    public init(_ token: String? = nil) {
        self.token = Mutex(token)
    }

    public func read() -> String? {
        token.withLock { $0 }
    }

    public func write(_ token: String) throws {
        self.token.withLock { $0 = token }
    }

    public func remove() throws {
        token.withLock { $0 = nil }
    }
}

/// Finds the token GitHub requests carry: the one the user stored, else the GitHub
/// command-line tool's own.
public struct GitHubToken: Sendable {
    public enum Origin: Sendable, Equatable { case keychain, githubCLI }

    public let store: any TokenStoring
    public let env: SystemEnvironment

    public init(store: any TokenStoring, env: SystemEnvironment) {
        self.store = store
        self.env = env
    }

    /// The token and where it came from, or nil when there is none.
    public func find() async -> (token: String, origin: Origin)? {
        guard !env.isDemo else { return nil }
        if let stored = store.read() { return (stored, .keychain) }
        // The host is named: without it the tool may answer with the token of a company's own
        // GitHub server, which is nobody else's business.
        guard let gh = env.tool("gh"),
              let out = try? await ProcessRunner.run(gh, ["auth", "token", "--hostname", "github.com"], timeout: 10), out.ok,
              let token = Self.clean(out.trimmed)
        else { return nil }
        return (token, .githubCLI)
    }

    /// A token as it goes into a request header, or nil if the text cannot be one: tokens
    /// are one run of printable characters, without spaces or line breaks.
    public static func clean(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 512,
              t.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 0x20 && $0.value < 0x7F })
        else { return nil }
        return t
    }
}
