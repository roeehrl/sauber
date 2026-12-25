import CryptoKit
import Foundation
import Testing
@testable import SauberCore

/// Check 1: checksums.txt carries the release key's signature.
@Suite struct ReleaseSignatureTests {
    private let release = SignedRelease()

    @Test func acceptsTheReleaseKeysSignature() throws {
        let checksums = release.checksums
        try ReleaseSignature.verify(
            checksums: checksums, signature: release.signature(of: checksums), publicKey: release.publicKey)
    }

    @Test func acceptsTheKeyAsPEM() throws {
        let checksums = release.checksums
        try ReleaseSignature.verify(
            checksums: checksums, signature: release.signature(of: checksums),
            publicKey: release.key.publicKey.pemRepresentation)
        // Line breaks and blanks around the base64 form do no harm either.
        try ReleaseSignature.verify(
            checksums: checksums, signature: release.signature(of: checksums), publicKey: "  \(release.publicKey)\n")
    }

    @Test func refusesTamperedChecksums() throws {
        let checksums = release.checksums
        let signature = try release.signature(of: checksums)
        var tampered = checksums
        tampered.append(contentsOf: Data("0000  evil.dmg\n".utf8))
        #expect(throws: UpdateError.badSignature) {
            try ReleaseSignature.verify(checksums: tampered, signature: signature, publicKey: release.publicKey)
        }
        var flipped = checksums
        flipped[0] ^= 0x01
        #expect(throws: UpdateError.badSignature) {
            try ReleaseSignature.verify(checksums: flipped, signature: signature, publicKey: release.publicKey)
        }
    }

    @Test func refusesATamperedSignature() throws {
        let checksums = release.checksums
        var signature = try release.signature(of: checksums)
        signature[signature.count - 1] ^= 0x01
        #expect(throws: UpdateError.badSignature) {
            try ReleaseSignature.verify(checksums: checksums, signature: signature, publicKey: release.publicKey)
        }
        for junk in [Data(), Data("not a signature".utf8), Data(count: 64)] {
            #expect(throws: UpdateError.badSignature) {
                try ReleaseSignature.verify(checksums: checksums, signature: junk, publicKey: release.publicKey)
            }
        }
    }

    @Test func refusesASignatureMadeWithAnotherKey() throws {
        let checksums = release.checksums
        let other = P256.Signing.PrivateKey()
        let signature = try other.signature(for: checksums).derRepresentation
        #expect(throws: UpdateError.badSignature) {
            try ReleaseSignature.verify(checksums: checksums, signature: signature, publicKey: release.publicKey)
        }
    }

    @Test func aBuildWithoutAKeyVerifiesNothing() throws {
        let checksums = release.checksums
        let signature = try release.signature(of: checksums)
        for key in [nil, ""] as [String?] {
            #expect(throws: UpdateError.blocked(.noReleaseKey)) {
                try ReleaseSignature.verify(checksums: checksums, signature: signature, publicKey: key)
            }
        }
        #expect(throws: UpdateError.badReleaseKey) {
            try ReleaseSignature.verify(checksums: checksums, signature: signature, publicKey: "bm90IGEga2V5")
        }
    }

    /// The release script signs with openssl: that exact format must verify.
    @Test func verifiesWhatOpenSSLSigns() throws {
        let openssl = URL(fileURLWithPath: "/usr/bin/openssl")
        guard FileManager.default.isExecutableFile(atPath: openssl.path) else { return }
        let folder = try TempFolder()
        let key = folder.url.appendingPathComponent("release.pem").path
        let list = folder.url.appendingPathComponent("checksums.txt")
        let signature = folder.url.appendingPathComponent("checksums.txt.sig")
        let publicKey = folder.url.appendingPathComponent("release.pub.der")
        try Data("deadbeef  Sauber-1.5.0.dmg\n".utf8).write(to: list)

        func run(_ arguments: [String]) throws -> ProcessOutput {
            try ProcessRunner.runBlocking(openssl, arguments, timeout: 30)
        }
        #expect(try run(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", key]).ok)
        #expect(try run(["dgst", "-sha256", "-sign", key, "-out", signature.path, list.path]).ok)
        #expect(try run(["ec", "-in", key, "-pubout", "-outform", "DER", "-out", publicKey.path]).ok)

        let embedded = try Data(contentsOf: publicKey).base64EncodedString()
        try ReleaseSignature.verify(
            checksums: Data(contentsOf: list), signature: Data(contentsOf: signature), publicKey: embedded)
        #expect(throws: UpdateError.badSignature) {
            try ReleaseSignature.verify(
                checksums: Data("deadbeef  Sauber-1.5.1.dmg\n".utf8), signature: Data(contentsOf: signature), publicKey: embedded)
        }
    }
}

/// Check 2: the download is in the signed list.
@Suite struct ChecksumsTests {
    private let digest = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

    @Test func readsTheListShasumWrites() throws {
        let list = Data("""
            \(digest)  Sauber-1.5.0.dmg
            \(digest.uppercased()) *Sauber-1.5.0-binary.dmg
            \(digest)\tchecksums-with-tab.txt

            """.utf8)
        let parsed = Checksums.parse(list)
        #expect(parsed.count == 3)
        #expect(parsed["Sauber-1.5.0.dmg"] == digest)
        #expect(parsed["Sauber-1.5.0-binary.dmg"] == digest, "a binary-mode star is dropped and the digest is lowercased")
        #expect(parsed["checksums-with-tab.txt"] == digest)
        #expect(try Checksums.digest(for: "Sauber-1.5.0.dmg", in: list) == digest)
    }

    @Test func ignoresLinesThatAreNotEntries() {
        let list = Data("""
            # a comment
            \(digest.dropLast())  short-digest.dmg
            \(digest.dropLast())g  not-hex.dmg
            \(digest)  name with spaces.dmg
            \(digest)
            just-a-name.dmg

            """.utf8)
        #expect(Checksums.parse(list).isEmpty)
    }

    @Test func aMissingEntryIsAnError() {
        let list = Data("\(digest)  Sauber-1.5.0.dmg\n".utf8)
        #expect(throws: UpdateError.noChecksum("Sauber-1.5.1.dmg")) {
            try Checksums.digest(for: "Sauber-1.5.1.dmg", in: list)
        }
        #expect(throws: UpdateError.noChecksum("Sauber-1.5.0.dmg")) {
            try Checksums.digest(for: "Sauber-1.5.0.dmg", in: Data())
        }
    }

    @Test func hashesFilesAsShasumDoes() throws {
        let folder = try TempFolder()
        let empty = folder.url.appendingPathComponent("empty")
        try Data().write(to: empty)
        #expect(try Checksums.sha256(of: empty) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        let abc = folder.url.appendingPathComponent("abc")
        try Data("abc".utf8).write(to: abc)
        #expect(try Checksums.sha256(of: abc) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        // Larger than one read.
        let big = folder.url.appendingPathComponent("big")
        let data = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0) })
        try data.write(to: big)
        #expect(try Checksums.sha256(of: big) == Checksums.sha256(of: data))
        #expect(throws: (any Error).self) { try Checksums.sha256(of: folder.url.appendingPathComponent("missing")) }
    }
}

/// Check 3, as far as it can be tested without a developer certificate.
@Suite struct CodeSignatureTests {
    @Test func teamIdentifiersAreTenLettersAndDigits() {
        #expect(CodeSignature.isTeamIdentifier("J9WSQUD2PU"))
        for text in ["", "J9WSQUD2P", "J9WSQUD2PUX", "J9WSQUD2P\"", "J9WSQUD P!", "not set"] {
            #expect(!CodeSignature.isTeamIdentifier(text), "\(text) is not a team")
        }
    }

    @Test func anUnsignedFolderHasNoTeamAndIsRefused() throws {
        let folder = try TempFolder()
        let app = folder.url.appendingPathComponent("Sauber.app")
        try makeApp(at: app, version: "1.5.0")
        #expect(CodeSignature.teamIdentifier(of: app) == nil)
        #expect(throws: UpdateError.self) { try CodeSignature.verify(app, team: "J9WSQUD2PU") }
        // Nothing that is not a team ever reaches a requirement.
        #expect(throws: UpdateError.self) { try CodeSignature.verify(app, team: "X\" or anchor trusted or \"") }
    }

    @Test func tokensAreOneRunOfPrintableCharacters() {
        #expect(GitHubToken.clean("  ghp_abcDEF123\n") == "ghp_abcDEF123")
        #expect(GitHubToken.clean("github_pat_11AB_cd") == "github_pat_11AB_cd")
        for text in ["", "   ", "two words", "line\nbreak", "tab\there", "caf\u{e9}", String(repeating: "a", count: 600)] {
            #expect(GitHubToken.clean(text) == nil)
        }
    }
}
