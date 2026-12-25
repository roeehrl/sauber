import Foundation
import SauberCore
import Synchronization

/// Start-up of the helper: listen on the Mach service, answer the app, quit when idle.
enum HelperDaemon {
    /// How long the helper stays around with nothing to do.
    static let idleSeconds: TimeInterval = 30

    static func run() -> Never {
        // Read once, now. After an update the app on disk is newer than this running
        // helper, and the app compares the two to know that it must start a fresh one.
        let version = AppInfo.version

        if CommandLine.arguments.contains("--version") {
            print("SauberHelper \(version)")
            exit(0)
        }
        guard getuid() == 0 else {
            FileHandle.standardError.write(Data("SauberHelper is started by launchd, as root, when Sauber needs it.\n".utf8))
            exit(64)
        }

        // Only Sauber's app and command, signed by the same developer team as this helper,
        // may talk to it. A helper without a team (an ad hoc build) has no one it can trust
        // and refuses all.
        let requirement = HelperSigning.callerRequirement()
        if requirement == nil {
            FileHandle.standardError.write(Data("SauberHelper is not signed by a developer team: every connection is refused.\n".utf8))
        }

        let service = HelperService(version: version, requirement: requirement, idle: IdleExit(after: idleSeconds))
        let listener = NSXPCListener(machServiceName: AppInfo.helperLabel)
        if let requirement {
            listener.setConnectionCodeSigningRequirement(requirement)
        }
        listener.delegate = service
        listener.resume()
        service.idle.start()

        withExtendedLifetime((service, listener)) {
            dispatchMain()
        }
    }
}

/// Accepts connections and answers the one method the helper has.
final class HelperService: NSObject, NSXPCListenerDelegate, SauberHelperXPC, Sendable {
    let version: String
    let requirement: String?
    let idle: IdleExit
    private let executor = HelperExecutor()

    init(version: String, requirement: String?, idle: IdleExit) {
        self.version = version
        self.requirement = requirement
        self.idle = idle
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let requirement else { return false }
        // The listener already checks the signature; setting it on the connection as well
        // has every single message checked.
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: SauberHelperXPC.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func handle(_ request: Data, withReply reply: @escaping @Sendable (Data) -> Void) {
        idle.begin()
        defer { idle.end() }

        // The user at the other end, as the system reports it: never taken from the request.
        let caller = NSXPCConnection.current().map { UInt32($0.effectiveUserIdentifier) }
        let answer: HelperReply
        do {
            let decoded = try HelperWire.decodeRequest(request)
            answer = executor.answer(decoded, callerUID: caller, version: version)
        } catch {
            answer = HelperReply(ok: false, output: "Refused: \(error)")
        }
        reply(HelperWire.encode(answer))
    }
}

/// Quits the helper once it has had nothing to do for a while, so no root process sits
/// around between tasks and an updated app always gets a fresh helper.
final class IdleExit: Sendable {
    private struct State {
        var active = 0
        var generation = 0
    }

    private let state = Mutex(State())
    private let delay: TimeInterval

    init(after delay: TimeInterval) {
        self.delay = delay
    }

    /// Starts the countdown after launch.
    func start() {
        schedule(state.withLock { $0.generation })
    }

    /// A task has started.
    func begin() {
        state.withLock {
            $0.active += 1
            $0.generation += 1
        }
    }

    /// A task has ended.
    func end() {
        let generation = state.withLock { state -> Int in
            state.active -= 1
            state.generation += 1
            return state.generation
        }
        schedule(generation)
    }

    /// Quits after the delay unless something has happened in between.
    private func schedule(_ generation: Int) {
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            let quiet = state.withLock { $0.active == 0 && $0.generation == generation }
            if quiet { exit(0) }
        }
    }
}
