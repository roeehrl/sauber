import CryptoKit
import Foundation
import Security

/// The four things that must hold before a new version replaces this one, in the order
/// they are checked.
public enum UpdateCheckStep: String, Sendable, Codable, CaseIterable {
    /// checksums.txt carries a signature made with the release key built into this copy.
    case releaseSignature
    /// The download's SHA-256 is in that signed list.
    case checksum
    /// The new app is signed by the same Apple developer team as the running one.
    case developer
    /// Gatekeeper accepts the new app, which means Apple notarized it.
    case notarization
}

/// Where one check is.
public enum UpdateCheckState: Sendable, Equatable {
    case waiting
    case running
    case passed
    /// With the reason, in plain words.
    case failed(String)
}

// MARK: - 1. The release signature

/// Check 1: checksums.txt is signed with the release key.
///
/// The key is ECDSA P-256. The build embeds its public half as base64 of the DER form
/// (`openssl ec -pubout -outform DER | base64`); a PEM block is read too. The signature is
/// ASN.1 DER over the SHA-256 of the file, as `openssl dgst -sha256 -sign` writes it.
public enum ReleaseSignature {
    public static func verify(checksums: Data, signature: Data, publicKey: String?) throws {
        guard let publicKey, !publicKey.isEmpty else { throw UpdateError.blocked(.noReleaseKey) }
        let key = try key(from: publicKey)
        guard let parsed = try? P256.Signing.ECDSASignature(derRepresentation: signature),
              key.isValidSignature(parsed, for: checksums)
        else { throw UpdateError.badSignature }
    }

    static func key(from text: String) throws -> P256.Signing.PublicKey {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let der = Data(base64Encoded: trimmed), let key = try? P256.Signing.PublicKey(derRepresentation: der) {
            return key
        }
        if let key = try? P256.Signing.PublicKey(pemRepresentation: trimmed) { return key }
        throw UpdateError.badReleaseKey
    }
}

// MARK: - 2. The checksum

/// Check 2: the download is the file checksums.txt lists.
public enum Checksums {
    /// The entries of a checksums file, as `shasum -a 256` writes it: 64 hex digits, blanks,
    /// then the file name (with a "*" in front in binary mode). Other lines are ignored.
    public static func parse(_ data: Data) -> [String: String] {
        var out: [String: String] = [:]
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count == 2, fields[0].count == 64, fields[0].allSatisfy(\.isHexDigit) else { continue }
            let name = fields[1].hasPrefix("*") ? fields[1].dropFirst() : fields[1]
            out[String(name)] = fields[0].lowercased()
        }
        return out
    }

    /// The SHA-256 the list gives for `name`.
    public static func digest(for name: String, in checksums: Data) throws -> String {
        guard let digest = parse(checksums)[name] else { throw UpdateError.noChecksum(name) }
        return digest
    }

    /// The SHA-256 of a file, as lowercase hex. Read in pieces, so a large file is fine.
    public static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - 3. The code signature

/// Check 3: who signed an app, asked of macOS itself (the Security framework), not read
/// from a tool's output.
public enum CodeSignature {
    /// The Apple developer team that signed the app or program at `url`, or nil when it is
    /// not signed by one (unsigned, or signed ad hoc).
    public static func teamIdentifier(of url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let team = dict[kSecCodeInfoTeamIdentifier as String] as? String, isTeamIdentifier(team)
        else { return nil }
        return team
    }

    /// Throws unless the app at `url` has a valid signature, everything inside it included,
    /// that chains to Apple and was made by `team`.
    public static func verify(_ url: URL, team: String) throws {
        guard isTeamIdentifier(team) else { throw UpdateError.codeSignatureInvalid(L("\"\(team)\" is not a developer team")) }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code) == errSecSuccess, let code else {
            throw UpdateError.codeSignatureInvalid(L("it cannot be read"))
        }
        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecRequirementCreateWithString(text as CFString, SecCSFlags(), &requirement) == errSecSuccess, let requirement else {
            throw UpdateError.codeSignatureInvalid(L("the requirement for team \(team) cannot be built"))
        }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        var failure: Unmanaged<CFError>?
        let status = SecStaticCodeCheckValidityWithErrors(code, flags, requirement, &failure)
        let reason = failure?.takeRetainedValue()
        guard status == errSecSuccess else {
            if status == errSecCSReqFailed {
                guard let other = teamIdentifier(of: url) else {
                    throw UpdateError.codeSignatureInvalid(L("it is signed by no developer team, not by team \(team)"))
                }
                throw UpdateError.codeSignatureInvalid(L("it is signed by team \(other), not by team \(team)"))
            }
            let message = reason.map { CFErrorCopyDescription($0) as String }
                ?? (SecCopyErrorMessageString(status, nil) as String?) ?? L("error \(String(status))")
            throw UpdateError.codeSignatureInvalid(message)
        }
    }

    /// Team identifiers are ten letters and digits. Anything else never goes into a
    /// requirement.
    static func isTeamIdentifier(_ text: String) -> Bool {
        text.count == 10 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
}

// MARK: - 4. Gatekeeper

/// Check 4: macOS would let the user open the new app, which for a downloaded app means
/// it carries Apple's notarization.
public enum Gatekeeper {
    /// A fixed path: nothing found earlier in a search path may stand in for it.
    static let spctl = URL(fileURLWithPath: "/usr/sbin/spctl")

    public static func assess(_ app: URL) async throws {
        let result: ProcessOutput
        do {
            result = try await ProcessRunner.run(spctl, ["--assess", "--type", "execute", app.path], timeout: 120)
        } catch {
            throw UpdateError.gatekeeperRejected(UpdateError.text(error))
        }
        guard result.ok else {
            let said = (result.errorText + result.text).trimmingCharacters(in: .whitespacesAndNewlines)
            // "…/Sauber.app: rejected" → "rejected"
            let short = said.split(whereSeparator: \.isNewline).first.map { line -> String in
                line.hasPrefix(app.path + ": ") ? String(line.dropFirst(app.path.count + 2)) : String(line)
            }
            throw UpdateError.gatekeeperRejected(short ?? "")
        }
    }
}
