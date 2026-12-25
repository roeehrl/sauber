import Foundation

// PLACEHOLDER: replaced by the real implementations. The names and signatures are the
// contract Settings relies on.

/// "Open Sauber at login".
public enum LoginItem {
    public static var isEnabled: Bool { false }
    public static func setEnabled(_ on: Bool) throws {}
}

/// The weekly scan that runs without the app being open.
public enum ScheduledScan {
    public static var isInstalled: Bool { false }
    /// Installs, changes or removes the schedule so it matches the settings.
    public static func apply(_ settings: SauberSettings) throws {}
}
