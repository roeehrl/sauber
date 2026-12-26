import Foundation

/// A version as releases are numbered: "1.5.0", "v1.5.0", "1.5.0-rc.1", "1.5.0+build".
/// Exactly three numbers, an optional pre-release part, and build details that are ignored.
public struct SemanticVersion: Sendable, Equatable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    /// "rc.1" → ["rc", "1"]. Empty for a final version.
    public let prerelease: [String]

    /// Nil when the text is not a version.
    public init?(_ text: String) {
        var s = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if s.hasPrefix("v") { s = s.dropFirst() }
        if let plus = s.firstIndex(of: "+") {
            // Ignored when versions are compared, but it must still be build details and
            // not, say, a path.
            guard Self.identifiers(s[s.index(after: plus)...]) != nil else { return nil }
            s = s[..<plus]
        }
        var pre: Substring?
        if let dash = s.firstIndex(of: "-") {
            pre = s[s.index(after: dash)...]
            s = s[..<dash]
        }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part) else { return nil }
            numbers.append(n)
        }
        var identifiers: [String] = []
        if let pre {
            guard let found = Self.identifiers(pre) else { return nil }
            identifiers = found
        }
        major = numbers[0]
        minor = numbers[1]
        patch = numbers[2]
        prerelease = identifiers
    }

    /// "rc.1" → ["rc", "1"]: letters, digits and dashes between dots, or nil.
    private static func identifiers(_ text: Substring) -> [String]? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }) else { return nil }
        return parts.map(String.init)
    }

    public var description: String {
        let core = "\(major).\(minor).\(patch)"
        return prerelease.isEmpty ? core : core + "-" + prerelease.joined(separator: ".")
    }

    /// Order as semver.org defines it: the three numbers first; a pre-release is below its
    /// own release; pre-release parts compare number by number, and a number is below a word.
    public static func < (a: SemanticVersion, b: SemanticVersion) -> Bool {
        for (x, y) in [(a.major, b.major), (a.minor, b.minor), (a.patch, b.patch)] where x != y {
            return x < y
        }
        if a.prerelease.isEmpty || b.prerelease.isEmpty {
            return !a.prerelease.isEmpty && b.prerelease.isEmpty
        }
        for (x, y) in zip(a.prerelease, b.prerelease) where x != y {
            switch (Int(x), Int(y)) {
            case let (nx?, ny?): return nx < ny
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return x < y
            }
        }
        return a.prerelease.count < b.prerelease.count
    }
}

/// How Sauber decides whether a release is worth offering.
public enum UpdateVersion {
    /// What a copy that is not inside the app calls itself (`AppInfo.version`).
    public static let development = "0.0.0-dev"

    public static func isDevelopment(_ version: String) -> Bool {
        guard let v = SemanticVersion(version) else { return false }
        return v.major == 0 && v.minor == 0 && v.patch == 0 && v.prerelease == ["dev"]
    }

    /// Whether `candidate` is newer than `current`. A development build is never newer and
    /// is older than any release. A candidate that is not a version is never newer; a
    /// current version that is not one is older than any release.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let a = SemanticVersion(candidate), !isDevelopment(candidate) else { return false }
        if isDevelopment(current) { return true }
        guard let b = SemanticVersion(current) else { return true }
        return a > b
    }
}
