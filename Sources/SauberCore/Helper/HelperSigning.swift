import Foundation
import Security

/// Who signed the running program. The app and the helper use it to make sure they only
/// ever talk to each other.
public enum HelperSigning {
    /// The Apple developer team that signed this program, or nil when it is unsigned, signed
    /// ad hoc (every `swift build`), or its signature no longer matches the code.
    public static func ownTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code else { return nil }
        guard SecCodeCheckValidity(code, SecCSFlags(), nil) == errSecSuccess else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let team = dictionary[kSecCodeInfoTeamIdentifier as String] as? String,
              isTeamIdentifier(team)
        else { return nil }
        return team
    }

    /// Ten capital letters and digits, as Apple issues them. Checked before a team is put
    /// into a requirement, so nothing else can end up in one.
    public static func isTeamIdentifier(_ text: String) -> Bool {
        text.utf8.count == 10 && text.utf8.allSatisfy { ($0 >= 65 && $0 <= 90) || ($0 >= 48 && $0 <= 57) }
    }

    /// The names the parts of Sauber are signed under (`codesign --identifier`). The helper
    /// answers only the app and the command; the app talks only to the helper.
    public static let appIdentifiers = [AppInfo.bundleID, AppInfo.bundleID + ".cli"]
    public static let helperIdentifiers = [AppInfo.helperLabel]

    /// Letters, digits, dot and dash, as a signing identifier is written. Checked before a
    /// name is put into a requirement, so nothing else can end up in one.
    public static func isSigningIdentifier(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 255 && text.utf8.allSatisfy {
            ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 46 || $0 == 45
        }
    }

    /// The rule the other end of a connection must meet: signed with a certificate Apple
    /// issued to this team. Nil for anything that is not a team identifier.
    public static func requirement(team: String) -> String? {
        guard isTeamIdentifier(team) else { return nil }
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// The same rule, narrowed to the programs signed under one of `identifiers`. Being
    /// signed by the team is not enough: another program of the same developer, or anything
    /// that can load code into one, would otherwise be able to give the root helper work.
    /// Nil when there is no identifier to name or one of them is not an identifier.
    public static func requirement(team: String, identifiers: [String]) -> String? {
        guard let signedByTeam = requirement(team: team), !identifiers.isEmpty,
              identifiers.allSatisfy(isSigningIdentifier)
        else { return nil }
        let named = identifiers.map { "identifier \"\($0)\"" }.joined(separator: " or ")
        return "(\(named)) and \(signedByTeam)"
    }

    /// The rule for "signed by the same team as me", or nil when this program has no team.
    public static func sameTeamRequirement() -> String? {
        ownTeamIdentifier().flatMap(requirement(team:))
    }

    /// What the helper asks of whoever connects to it: Sauber's app or command, signed by
    /// the helper's own team. Nil when the helper has no team, and then it answers no one.
    public static func callerRequirement() -> String? {
        ownTeamIdentifier().flatMap { requirement(team: $0, identifiers: appIdentifiers) }
    }
}

/// The Sauber.app this code runs inside.
public enum SauberBundle {
    /// The app around the running program, if that app is Sauber. `AppInfo.appBundleURL` is
    /// any app the program happens to sit in (a test runner sits inside Xcode.app), and
    /// neither the helper nor the schedule may be set up, or taken down, from there.
    public static var url: URL? {
        guard let app = AppInfo.appBundleURL, isSauber(app) else { return nil }
        return app
    }

    /// Whether the app at `app` says it is Sauber.
    public static func isSauber(_ app: URL) -> Bool {
        info(of: app)?["CFBundleIdentifier"] as? String == AppInfo.bundleID
    }

    /// The version of the app around the running program as its file says now. After an
    /// update that is not the version this program is.
    public static var versionOnDisk: String? {
        url.flatMap(info(of:))?["CFBundleShortVersionString"] as? String
    }

    private static func info(of app: URL) -> [String: Any]? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
    }

    /// The program was started to show sample data (`--demo`) or to draw the screens
    /// (`--snapshot`): nothing on the disk or in launchd may change.
    public static var showsSampleData: Bool {
        let arguments = CommandLine.arguments.dropFirst()
        return arguments.contains("--demo") || arguments.contains("--snapshot")
    }
}
