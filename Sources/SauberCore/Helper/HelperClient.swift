import Foundation
import ServiceManagement
import Synchronization

/// The app's end of the helper: registers it with macOS and sends it tasks.
///
/// The helper is a launch daemon inside the app (`Contents/Library/LaunchDaemons`), so macOS
/// installs and removes it with the app, lists it under Login Items, and asks the user to
/// allow it once. Tasks go over XPC to the helper's Mach service; the connection only
/// opens to Sauber's helper, signed by the same team as the app.
public final class SauberHelperClient: PrivilegedHelper {
    private let requirement: String
    /// The version of the Sauber.app this process runs from, as the disk has it now.
    private let versionOnDisk: @Sendable () -> String?
    /// The same, read once when the client was made at start-up.
    private let versionAtStart: String?

    /// The daemon's property list inside the app.
    public static var plistName: String { AppInfo.helperLabel + ".plist" }

    /// Nil unless `team` is an Apple developer team. Make it when the program starts: it notes
    /// which version of the app that was.
    public init?(
        team: String, versionOnDisk: @escaping @Sendable () -> String? = { SauberBundle.versionOnDisk }
    ) {
        guard let requirement = HelperSigning.requirement(team: team, identifiers: HelperSigning.helperIdentifiers) else {
            return nil
        }
        self.requirement = requirement
        self.versionOnDisk = versionOnDisk
        self.versionAtStart = versionOnDisk()
    }

    /// Whether this copy of the app carries the helper at all.
    public static var isBundled: Bool {
        guard let app = SauberBundle.url else { return false }
        let fm = FileManager.default
        return fm.fileExists(atPath: app.appendingPathComponent("Contents/Library/LaunchDaemons/\(plistName)").path)
            && fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/SauberHelper").path)
    }

    public func status() async -> HelperStatus {
        guard Self.isBundled else { return .unavailable }
        let registered = Self.status(of: SMAppService.daemon(plistName: Self.plistName))
        // macOS tells only the app itself whether its daemon is registered. The `sauber`
        // command inside the app finds out by asking the helper directly.
        if registered == .notInstalled, !Self.isTheApp, (try? await send(.version, timeout: 5))?.ok == true {
            return .installed
        }
        return registered
    }

    /// Whether this process is Sauber.app itself and not the command inside it.
    private static var isTheApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    private static func status(of service: SMAppService) -> HelperStatus {
        switch service.status {
        case .enabled: .installed
        case .requiresApproval: .needsApproval
        case .notRegistered, .notFound: .notInstalled
        @unknown default: .notInstalled
        }
    }

    public func version() async -> String? {
        guard await status() == .installed,
              let reply = try? await send(.version, timeout: 15), reply.ok, !reply.output.isEmpty
        else { return nil }
        return reply.output
    }

    /// Registers the helper with macOS. The first time, macOS wants the user to allow it:
    /// Login Items in System Settings is opened for that, and `status()` says
    /// `.needsApproval` until they do.
    public func install() async throws {
        guard Self.isBundled else {
            throw HelperError.unavailable(L("This copy of Sauber has no helper tool inside it"))
        }
        let service = SMAppService.daemon(plistName: Self.plistName)
        if Self.status(of: service) == .installed { return }
        do {
            try service.register()
        } catch {
            // Registering what is already registered is refused. What counts is where it
            // stands afterwards.
            if Self.status(of: service) == .notInstalled {
                throw HelperError.failed(L("macOS did not accept the helper tool: \(error.localizedDescription)"))
            }
        }
        if Self.status(of: service) == .needsApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    public func uninstall() async throws {
        guard Self.isBundled else { return }
        let service = SMAppService.daemon(plistName: Self.plistName)
        guard Self.status(of: service) != .notInstalled else { return }
        do {
            try await service.unregister()
        } catch {
            throw HelperError.failed(L("macOS did not remove the helper tool: \(error.localizedDescription)"))
        }
    }

    public func run(_ task: HelperTask) async throws -> HelperReply {
        // `sauber update` can replace the app while it is open. macOS can then no longer say
        // who signed the running copy, and the helper refuses it.
        guard versionOnDisk() == versionAtStart else {
            throw HelperError.unavailable(L("Sauber was updated while it was open. Quit and reopen it to use the helper tool"))
        }
        switch await status() {
        case .installed:
            break
        case .needsApproval:
            throw HelperError.unavailable(L("The helper tool is waiting to be allowed in System Settings, Login Items"))
        case .notInstalled:
            throw HelperError.unavailable(L("The helper tool is not installed"))
        case .unavailable:
            throw HelperError.unavailable(L("This copy of Sauber has no helper tool"))
        }
        // The helper stops a task after its own time limit; the extra half minute is for
        // the answer to arrive.
        return try await send(.task(task), timeout: task.timeout + 30)
    }

    // MARK: - The connection

    /// Sends one request over a connection of its own and waits for the answer. An error on
    /// the connection or no answer within `timeout` is a failure, never a guess.
    private func send(_ request: HelperRequest, timeout: TimeInterval) async throws -> HelperReply {
        let payload: Data
        do {
            payload = try HelperWire.encode(request)
        } catch {
            throw HelperError.failed(L("The request could not be written"))
        }

        let connection = NSXPCConnection(machServiceName: AppInfo.helperLabel, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: SauberHelperXPC.self)
        connection.setCodeSigningRequirement(requirement)
        connection.resume()
        defer { connection.invalidate() }

        // A task that is cancelled stops waiting. The helper may still finish its job.
        let once = ResumeOnce<Data>()
        let answer: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
            once.set(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                once.resume(throwing: HelperError.failed(L("The helper tool did not answer: \(error.localizedDescription)")))
            }
            guard let helper = proxy as? any SauberHelperXPC else {
                once.resume(throwing: HelperError.failed(L("The helper tool could not be reached")))
                return
            }
            helper.handle(payload) { data in
                once.resume(returning: data)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                once.resume(throwing: HelperError.failed(L("The helper tool took too long to answer")))
            }
        }
        } onCancel: {
            once.resume(throwing: CancellationError())
        }

        do {
            return try HelperWire.decodeReply(answer)
        } catch {
            throw HelperError.failed(L("The helper tool's answer could not be read"))
        }
    }
}

/// Lets several callbacks race to finish one wait; only the first one counts.
private final class ResumeOnce<Value: Sendable>: Sendable {
    private struct State {
        var waiting: CheckedContinuation<Value, any Error>?
        /// The first answer. It can come before there is anyone to give it to.
        var result: Result<Value, any Error>?
    }

    private let state = Mutex(State())

    func set(_ continuation: CheckedContinuation<Value, any Error>) {
        let early = state.withLock { s in
            if s.result == nil { s.waiting = continuation }
            return s.result
        }
        if let early { continuation.resume(with: early) }
    }

    func resume(returning value: Value) { finish(.success(value)) }

    func resume(throwing error: any Error) { finish(.failure(error)) }

    private func finish(_ result: Result<Value, any Error>) {
        let waiting = state.withLock { s -> CheckedContinuation<Value, any Error>? in
            guard s.result == nil else { return nil }
            s.result = result
            defer { s.waiting = nil }
            return s.waiting
        }
        waiting?.resume(with: result)
    }
}

/// Keeps the helper in step with the app after an update.
public enum HelperRefresh {
    public enum Outcome: Sendable, Equatable {
        /// Not installed, or already the app's version: nothing to do.
        case current
        /// It was another version and has been registered again.
        case refreshed(from: String)
        case failed(String)
    }

    /// Asks an installed helper for its version and registers it again if that is not the
    /// app's. Call it once after the app starts.
    public static func refreshIfOutdated(
        _ helper: any PrivilegedHelper, appVersion: String = AppInfo.version
    ) async -> Outcome {
        guard await helper.status() == .installed, let running = await helper.version(), running != appVersion else {
            return .current
        }
        do {
            try await helper.uninstall()
            try await helper.install()
            return .refreshed(from: running)
        } catch {
            return .failed("\(error)")
        }
    }
}
