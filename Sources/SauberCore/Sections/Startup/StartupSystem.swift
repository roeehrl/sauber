import Darwin
import Foundation

/// The two things the Startup section asks of the running system: launchd, through
/// `launchctl`, and code signatures. Tests hand in their own, so no test ever talks to the
/// real launchd.
public struct StartupSystem: Sendable {
    /// The user launch agents run as.
    public var uid: UInt32
    /// Runs `launchctl` with these arguments. Nil when launchd cannot be asked: the demo, a
    /// folder of fixtures, or a tool that would not start.
    public var launchctl: @Sendable ([String]) async -> ProcessOutput?
    /// Who signed the program at this place.
    public var signature: @Sendable (URL) -> StartupSigning
    /// How long to wait between two looks at a job that was told to stop.
    public var settle: Duration

    public init(
        uid: UInt32,
        launchctl: @escaping @Sendable ([String]) async -> ProcessOutput?,
        signature: @escaping @Sendable (URL) -> StartupSigning,
        settle: Duration = .milliseconds(250)
    ) {
        self.uid = uid
        self.launchctl = launchctl
        self.signature = signature
        self.settle = settle
    }

    /// The real thing. launchd is only asked when `env` is the real system: a stand-in root
    /// has no launchd of its own, and the demo starts no process.
    public static func live(_ env: SystemEnvironment) -> StartupSystem {
        StartupSystem(
            uid: getuid(),
            launchctl: { arguments in
                guard env.isRealRoot, !env.isDemo else { return nil }
                return try? await ProcessRunner.run(URL(fileURLWithPath: "/bin/launchctl"), arguments, timeout: 20)
            },
            signature: { url in
                env.isDemo ? .unknown : StartupSignature.read(url)
            })
    }

    /// The domain user launch agents live in: "gui/501".
    public var guiDomain: String { "gui/\(uid)" }
}
