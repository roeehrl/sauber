import Foundation

/// The pages of System Settings Sauber sends the user to. macOS has no way for an app to
/// grant itself Full Disk Access or approve its own helper; the user does both there.
public enum SystemSettingsLink: String, Sendable, CaseIterable {
    /// Privacy & Security, where Full Disk Access is one of the entries.
    case privacyAndSecurity
    /// Privacy & Security, opened at Full Disk Access where macOS knows the anchor. Where
    /// it does not, the page opens at its top.
    case fullDiskAccess
    /// General, Login Items & Extensions: where a helper tool is allowed.
    case loginItems

    public var url: URL {
        // The strings are fixed and well formed, so the URL always exists.
        URL(string: address)!
    }

    private var address: String {
        switch self {
        case .privacyAndSecurity: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
        case .fullDiskAccess: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        case .loginItems: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        }
    }
}
