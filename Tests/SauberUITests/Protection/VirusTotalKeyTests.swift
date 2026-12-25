import Foundation
import Synchronization
import Testing
@testable import SauberCore
@testable import SauberUI

/// A Keychain that notes whether it was asked on the main thread, where a question from
/// macOS would freeze the app.
private final class WatchfulSecret: SecretStoring {
    private struct State { var value: String?; var onMain = false; var refuses = false }
    private let state: Mutex<State>

    init(_ value: String? = nil, refuses: Bool = false) { state = Mutex(State(value: value, refuses: refuses)) }

    var wasAskedOnMain: Bool { state.withLock { $0.onMain } }
    var value: String? { state.withLock { $0.value } }

    private func note() { if Thread.isMainThread { state.withLock { $0.onMain = true } } }

    func read() -> String? { note(); return value }
    func save(_ secret: String) throws {
        note()
        if state.withLock({ $0.refuses }) { throw HelperError.failed("The Keychain is locked") }
        state.withLock { $0.value = secret }
    }
    func remove() throws { note(); state.withLock { $0.value = nil } }
}

@MainActor @Suite struct VirusTotalKeyTests {
    private func model(_ secret: WatchfulSecret) -> ProtectionModel {
        let context = AppContext.fixture(home: FileManager.default.temporaryDirectory.appendingPathComponent("sauber-none/you"))
        return ProtectionModel(
            context: context, scanner: ProtectionScanner(context: context), secret: secret, fetcher: URLSessionVirusTotalFetcher())
    }

    @Test func theKeychainIsNeverAskedOnTheMainThread() async {
        let secret = WatchfulSecret()
        let m = model(secret)
        await m.refreshKeyState()
        #expect(!m.hasVirusTotalKey)
        #expect(await m.saveVirusTotalKey("  a-key \n"))
        #expect(secret.value == "a-key")
        #expect(m.hasVirusTotalKey)
        await m.refreshKeyState()
        #expect(m.hasVirusTotalKey)
        await m.removeVirusTotalKey()
        #expect(!m.hasVirusTotalKey)
        #expect(secret.value == nil)
        #expect(!secret.wasAskedOnMain)
    }

    @Test func aKeychainThatRefusesIsReported() async {
        let m = model(WatchfulSecret(refuses: true))
        #expect(await m.saveVirusTotalKey("a-key") == false)
        #expect(!m.hasVirusTotalKey)
        #expect(m.keyError?.contains("locked") == true)
        #expect(!m.isChangingKey)
    }
}
