import Foundation

// PLACEHOLDER: replaced by the real probe.

/// Finds out whether macOS lets Sauber read the folders it guards. There is no API to ask,
/// so the probe tries to list a few of them.
public enum AccessProbe {
    public enum Result: String, Sendable, Codable { case granted, missing, unknown }

    public static func fullDiskAccess(_ env: SystemEnvironment) -> Result {
        env.isDemo ? .granted : .unknown
    }
}
