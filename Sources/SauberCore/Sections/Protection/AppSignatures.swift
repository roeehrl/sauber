import Foundation
import Security

/// What an app's code signature says about where it comes from.
public struct AppSignature: Sendable, Codable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// Part of macOS, signed by Apple itself.
        case apple
        case appStore
        /// Signed by its developer and checked by Apple's notary service.
        case notarized
        /// Signed by its developer, not notarised.
        case developer
        /// Signed without an identity: the signature says nothing about who made it.
        case adHoc
        case unsigned
        /// The signature does not match the app: something changed after it was signed.
        case broken

        /// Apple vouches for it.
        public var isTrusted: Bool { self == .apple || self == .appStore || self == .notarized }
        /// Worth a look: nobody stands behind the app as it is on disk.
        public var fails: Bool { self == .adHoc || self == .unsigned || self == .broken }
    }

    public var path: String
    public var name: String
    public var bundleID: String?
    public var teamID: String?
    public var kind: Kind
    /// For an app that fails: what is wrong, in a sentence.
    public var problem: String?

    public var id: String { path }

    public init(path: String, name: String, bundleID: String? = nil, teamID: String? = nil, kind: Kind, problem: String? = nil) {
        self.path = path
        self.name = name
        self.bundleID = bundleID
        self.teamID = teamID
        self.kind = kind
        self.problem = problem
    }
}

/// The signature check of every installed app, added up.
public struct SignatureSummary: Sendable, Codable, Equatable {
    public var checked: Int
    /// Notarised, from the App Store, or part of macOS.
    public var trusted: Int
    public var developerSigned: Int
    /// Unsigned, signed without an identity, or changed since signing.
    public var failing: [AppSignature]
    public var detail: String
    public var verdict: Attention

    public init(checked: Int, trusted: Int, developerSigned: Int, failing: [AppSignature], detail: String, verdict: Attention) {
        self.checked = checked
        self.trusted = trusted
        self.developerSigned = developerSigned
        self.failing = failing
        self.detail = detail
        self.verdict = verdict
    }

    public static func summarize(_ apps: [AppSignature]) -> SignatureSummary {
        let trusted = apps.filter { $0.kind.isTrusted }.count
        let developer = apps.filter { $0.kind == .developer }.count
        let failing = apps.filter { $0.kind.fails }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        guard !apps.isEmpty else {
            return SignatureSummary(
                checked: 0, trusted: 0, developerSigned: 0, failing: [],
                detail: L("No apps were found in the Applications folders"),
                verdict: Attention(L("Nothing to check"), tone: .neutral))
        }
        guard !failing.isEmpty else {
            var parts: [String] = []
            if trusted > 0 { parts.append(L("\(trusted) apps notarised or from the App Store")) }
            if developer > 0 {
                parts.append(trusted > 0
                    ? L("\(developer) signed by their developer")
                    : L("\(developer) apps signed by their developer"))
            }
            return SignatureSummary(
                checked: apps.count, trusted: trusted, developerSigned: developer, failing: [],
                detail: parts.joined(separator: ", "), verdict: Attention(L("Valid"), tone: .accent))
        }

        let names = ProtectionFormat.list(failing.map(\.name))
        let label: String
        if failing.allSatisfy({ $0.kind == .broken }) {
            label = L("\(failing.count) damaged")
        } else if failing.allSatisfy({ $0.kind != .broken }) {
            label = L("\(failing.count) unsigned")
        } else {
            label = L("\(failing.count) to check")
        }
        let others = apps.count - failing.count
        // No number is shown, so one name or several is all a language has to tell apart.
        var detail = failing.count == 1 ? L("\(names) has no valid signature") : L("\(names) have no valid signature")
        if others > 0 { detail += "; " + L("the other \(others) apps are signed") }
        return SignatureSummary(
            checked: apps.count, trusted: trusted, developerSigned: developer, failing: failing,
            detail: detail, verdict: Attention(label, tone: .amber))
    }
}

/// Checks one app's signature. A protocol so tests can stand in for the Security framework.
public protocol CodeSignatureChecking: Sendable {
    func check(_ app: URL) -> AppSignature
}

/// The real check, with the Security framework. It reads the app and never changes it.
public struct SecurityCodeSignatureChecker: CodeSignatureChecking {
    /// The signature and the program are verified; the app's other files are not hashed one by
    /// one, which would take minutes for an app the size of Xcode. No network is used.
    static let flags = SecCSFlags(rawValue: kSecCSDoNotValidateResources | noNetwork)
    /// `kSecCSNoNetworkAccess`: never ask a server whether a certificate was revoked.
    static let noNetwork: UInt32 = 1 << 29
    /// `kSecCodeSignatureAdhoc`, in the signature's own flags.
    static let adHocFlag: UInt32 = 0x0002
    /// Apple's own App Store certificates: the first for Mac apps, the second for iPhone and
    /// iPad apps.
    static let appStoreRequirement = "anchor apple generic and (certificate leaf[field.1.2.840.113635.100.6.1.9] exists "
        + "or certificate leaf[field.1.2.840.113635.100.6.1.3] exists)"

    public init() {}

    public func check(_ app: URL) -> AppSignature {
        let name = app.deletingPathExtension().lastPathComponent
        var result = AppSignature(path: app.path, name: name, bundleID: Bundle(url: app)?.bundleIdentifier, kind: .broken)

        var created: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(Self.signedBundle(of: app) as CFURL, [], &created)
        guard createStatus == errSecSuccess, let code = created else {
            result.problem = L("macOS could not read this app’s signature: \(Self.message(createStatus))")
            return result
        }

        let status = SecStaticCodeCheckValidity(code, Self.flags, nil)
        if status == errSecCSUnsigned {
            result.kind = .unsigned
            result.problem = L("This app is not signed, so nothing says who made it or whether it was changed")
            return result
        }
        guard status == errSecSuccess else {
            result.problem = L("The signature does not match the app: \(Self.message(status))")
            return result
        }

        var information: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
        let info = information as? [String: Any] ?? [:]
        result.teamID = info[kSecCodeInfoTeamIdentifier as String] as? String
        let signatureFlags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0

        if signatureFlags & Self.adHocFlag != 0 {
            result.kind = .adHoc
            result.problem = L("This app is signed without an identity, so nothing says who made it")
        } else if satisfies(code, "anchor apple") {
            result.kind = .apple
        } else if satisfies(code, Self.appStoreRequirement) {
            result.kind = .appStore
        } else if satisfies(code, "notarized") {
            result.kind = .notarized
        } else {
            result.kind = .developer
        }
        return result
    }

    /// The bundle that carries the signature. An iPhone or iPad app on a Mac sits inside a
    /// plain wrapper folder, which points to it with a link.
    static func signedBundle(of app: URL) -> URL {
        let link = app.appendingPathComponent("WrappedBundle")
        guard FSScan.isSymlink(link) else { return app }
        let inner = link.resolvingSymlinksInPath()
        return inner.path.hasPrefix(app.resolvingSymlinksInPath().path + "/") ? inner : app
    }

    private func satisfies(_ code: SecStaticCode, _ requirement: String) -> Bool {
        var parsed: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &parsed) == errSecSuccess, let parsed else { return false }
        return SecStaticCodeCheckValidity(code, Self.flags, parsed) == errSecSuccess
    }

    private static func message(_ status: OSStatus) -> String {
        (SecCopyErrorMessageString(status, nil) as String?) ?? L("error \(String(status))")
    }
}

/// The apps in /Applications and ~/Applications, and in folders one level below them.
public enum InstalledApps {
    public static let folders = ["/Applications", "~/Applications"]

    public static func find(_ env: SystemEnvironment) -> [URL] {
        var out: [URL] = []
        var seen = Set<String>()
        func add(_ url: URL) {
            if seen.insert(url.resolvingSymlinksInPath().path).inserted { out.append(url) }
        }
        for folder in folders {
            for child in sorted(FSScan.children(env.expand(folder))) {
                if child.pathExtension == "app" {
                    add(child)
                } else if FSScan.isFolder(child) {
                    for inner in sorted(FSScan.children(child)) where inner.pathExtension == "app" { add(inner) }
                }
            }
        }
        return out
    }

    private static func sorted(_ urls: [URL]) -> [URL] {
        urls.filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.path < $1.path }
    }
}

/// Checks every installed app, a few at a time.
public struct AppSignatureScanner: Sendable {
    public let env: SystemEnvironment
    public let checker: any CodeSignatureChecking

    public init(env: SystemEnvironment, checker: any CodeSignatureChecking = SecurityCodeSignatureChecker()) {
        self.env = env
        self.checker = checker
    }

    /// One result per app, in the order the apps were found. Stops early when the task is
    /// cancelled and returns what it has.
    public func scan(progress: @escaping @Sendable (String) -> Void = { _ in }) async -> [AppSignature] {
        let apps = InstalledApps.find(env)
        let checker = self.checker
        return await withTaskGroup(of: (Int, AppSignature).self) { group in
            var results = [AppSignature?](repeating: nil, count: apps.count)
            var waiting = apps.enumerated().makeIterator()
            for _ in 0..<6 {
                guard let (i, url) = waiting.next() else { break }
                group.addTask { (i, checker.check(url)) }
            }
            for await (i, signature) in group {
                results[i] = signature
                guard !Task.isCancelled, let (next, url) = waiting.next() else { continue }
                progress(L("Checking the signature of \(url.deletingPathExtension().lastPathComponent)"))
                group.addTask { (next, checker.check(url)) }
            }
            return results.compactMap { $0 }
        }
    }
}
