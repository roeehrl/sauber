import Foundation

/// Apple's built-in malware rules: which version is installed and when it arrived.
public struct XProtectRules: Sendable, Codable, Equatable {
    /// "5380"
    public var version: String?
    public var updated: Date?
    /// The sentence under the row's title.
    public var detail: String
    public var verdict: Attention

    public init(version: String?, updated: Date?, detail: String, verdict: Attention) {
        self.version = version
        self.updated = updated
        self.detail = detail
        self.verdict = verdict
    }
}

/// Reads the XProtect bundle's own metadata. Opens two small property lists and nothing else.
public struct XProtectRulesReader: Sendable {
    /// Apple ships new rules every week or two. Older than this and something is holding
    /// the updates back.
    public static let freshDays = 45

    /// Where the rules live. macOS 15 and later keep the copy in use under /var/protected and
    /// refresh it on its own; the copy under /Library/Apple arrives with system updates.
    public static let bundles = [
        "/var/protected/xprotect/XProtect.bundle",
        "/Library/Apple/System/Library/CoreServices/XProtect.bundle",
    ]

    public let env: SystemEnvironment

    public init(env: SystemEnvironment) {
        self.env = env
    }

    public func read() -> XProtectRules {
        let found = Self.bundles.compactMap(candidate)
        // The copy with the higher version is the one macOS uses. The first wins a tie.
        var best: (version: String, updated: Date?)?
        for c in found where best == nil || Self.number(c.version) > Self.number(best!.version) {
            best = c
        }
        return Self.describe(version: best?.version, updated: best?.updated, now: env.now())
    }

    /// The row's words for a version and a date.
    public static func describe(version: String?, updated: Date?, now: Date) -> XProtectRules {
        guard let version else {
            return XProtectRules(
                version: nil, updated: nil,
                detail: L("Sauber could not find Apple’s built-in malware rules on this Mac"),
                verdict: Attention(L("Not found"), tone: .amber))
        }
        guard let updated else {
            return XProtectRules(
                version: version, updated: nil,
                detail: L("Apple’s built-in malware rules, version \(version)"),
                verdict: Attention(L("Installed"), tone: .accent))
        }
        let day = ProtectionFormat.day(updated, now: now)
        let age = now.timeIntervalSince(updated) / 86_400
        if age > Double(freshDays) {
            return XProtectRules(
                version: version, updated: updated,
                detail: L("Apple’s built-in malware rules were last updated \(day). macOS normally refreshes them every week or two"),
                verdict: Attention(L("Out of date"), tone: .amber))
        }
        return XProtectRules(
            version: version, updated: updated,
            detail: L("Apple’s built-in malware rules, last updated \(day)"),
            verdict: Attention(L("Up to date"), tone: .accent))
    }

    private func candidate(_ bundle: String) -> (version: String, updated: Date?)? {
        let contents = env.expand(bundle).appendingPathComponent("Contents")
        for name in ["Info.plist", "version.plist"] {
            let file = contents.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: file),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let version = plist["CFBundleShortVersionString"] as? String, !version.isEmpty
            else { continue }
            let installed = plist["InstallationTime"] as? Date
            let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
            return (version, installed ?? modified)
        }
        return nil
    }

    private static func number(_ version: String) -> Int {
        Int(version.prefix { $0.isNumber }) ?? 0
    }
}
