import Darwin
import Foundation
import Security

/// Reads who signed a program, with the Security framework. Only reads.
public enum StartupSignature {
    /// The signer of the program, app or script at `url`.
    ///
    /// The executable's own pages are checked against its signature; an app's resources are
    /// not, because that would read the whole bundle and the question here is only "who
    /// signed this".
    public static func read(_ url: URL) -> StartupSigning {
        // "Missing" is a strong word: it is what makes Sauber say an item is safe to remove.
        // Only a path that is really not there counts, not one this account may not look at.
        var st = stat()
        guard stat(url.path, &st) == 0 else {
            return (errno == ENOENT || errno == ENOTDIR) && !isOnAbsentVolume(url) ? .missing : .unknown
        }

        var created: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &created) == errSecSuccess, let code = created else {
            return .unknown
        }
        let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        let status = SecStaticCodeCheckValidity(code, flags, nil)
        if status == errSecCSUnsigned { return .unsigned }
        guard status == errSecSuccess else {
            return brokenStatuses.contains(status) ? .broken : .unknown
        }

        var appleOnly: SecRequirement?
        if SecRequirementCreateWithString("anchor apple" as CFString, [], &appleOnly) == errSecSuccess, let appleOnly,
           SecStaticCodeCheckValidity(code, flags, appleOnly) == errSecSuccess {
            return .apple
        }

        var copied: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &copied) == errSecSuccess,
              let info = copied as? [String: Any]
        else { return .unknown }

        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
        guard let leaf = certificates.first else {
            // A signature without a certificate chain was made on the Mac that built it.
            return .adHoc
        }
        let summary = SecCertificateCopySubjectSummary(leaf) as String? ?? ""
        return .developer(name: developerName(certificate: summary, team: team), team: team)
    }

    /// The path is on a disk that is not connected right now: "/Volumes/Backup/bin/tool".
    static func isOnAbsentVolume(_ url: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > 3, parts[1] == "Volumes" else { return false }
        return !FSScan.exists(URL(fileURLWithPath: "/Volumes/" + parts[2]))
    }

    /// Statuses that mean "there is a signature and the file no longer matches it".
    private static let brokenStatuses: Set<OSStatus> = [
        errSecCSSignatureFailed, errSecCSSignatureInvalid, errSecCSBadResource, errSecCSResourcesInvalid,
        errSecCSBadObjectFormat, errSecCSSignatureNotVerifiable, errSecCSSignatureUntrusted,
    ]

    /// The developer's name out of a certificate's summary.
    ///
    ///     "Developer ID Application: Google LLC (EQHXZ8M8AV)" → "Google LLC"
    ///
    /// Certificates Apple signs apps with on a developer's behalf (Mac App Store, TestFlight)
    /// do not name the developer, so those fall back to the team ID.
    static func developerName(certificate summary: String, team: String?) -> String {
        let named = ["Developer ID Application", "Apple Development", "Apple Distribution", "Mac Developer",
                     "3rd Party Mac Developer Application", "Developer ID Installer"]
        if let colon = summary.range(of: ": "), named.contains(String(summary[..<colon.lowerBound])) {
            var name = String(summary[colon.upperBound...])
            if let team, name.hasSuffix(" (\(team))") {
                name = String(name.dropLast(team.count + 3))
            } else if let open = name.range(of: " (", options: .backwards), name.hasSuffix(")") {
                name = String(name[..<open.lowerBound])
            }
            if !name.isEmpty { return name }
        }
        if let team, !team.isEmpty { return unnamed(team: team) }
        return summary.isEmpty ? L("A developer") : summary
    }

    /// What a developer is called when only the team ID is known: "Team 57T9237FN3".
    static func unnamed(team: String) -> String {
        L("Team \(team)")
    }
}
