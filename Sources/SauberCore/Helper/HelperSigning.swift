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

    /// The rule the other end of a connection must meet: signed with a certificate Apple
    /// issued to this team. Nil for anything that is not a team identifier.
    public static func requirement(team: String) -> String? {
        guard isTeamIdentifier(team) else { return nil }
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// The rule for "signed by the same team as me", or nil when this program has no team.
    public static func sameTeamRequirement() -> String? {
        ownTeamIdentifier().flatMap(requirement(team:))
    }
}
