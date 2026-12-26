import Foundation

/// LD Manager, the app for launch agents and daemons by the same maker. Sauber lists what
/// starts on its own and can turn it off or remove it; LD Manager is where a job is edited
/// and where it says why one fails. The two only send each other to the right place: a link
/// opens a screen and changes nothing, on either side.
public enum LDManager {
    public static let name = "LD Manager"
    public static let bundleID = "io.github.roeehrl.ldmanager"
    /// Where to get it.
    public static let downloadPage = URL(string: "https://codonic.dev/apps/ldmanager")!
    /// A link every version that understands links can open. Versions up to 0.1.5 cannot.
    public static let probe = URL(string: "ldmanager://doctor")!

    /// "ldmanager://job?label=com.example.report&scope=user": the job, selected in LD
    /// Manager's window. Nil for what LD Manager does not list: login items, and jobs an app
    /// registers from inside its own bundle or that only the system's record knows.
    public static func link(to item: StartupItem) -> URL? {
        guard item.kind != .loginItem, !item.label.isEmpty, let scope = scope(of: item) else { return nil }
        var parts = URLComponents()
        parts.scheme = "ldmanager"
        parts.host = "job"
        parts.queryItems = [URLQueryItem(name: "label", value: item.label), URLQueryItem(name: "scope", value: scope)]
        return parts.url
    }

    /// Which of LD Manager's lists the job is in, where the place of its file says so.
    static func scope(of item: StartupItem) -> String? {
        switch item.source {
        case .userAgents: "user"
        case .sharedAgents: "allUsers"
        case .daemons: "system"
        case .appBundle, .systemRecord: nil
        }
    }
}
