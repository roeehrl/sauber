import CoreServices
import Foundation
import Security

/// What an app's Info.plist says about it.
public struct AppBundleInfo: Sendable, Equatable {
    public var url: URL
    /// The file's name without ".app": what Finder shows.
    public var name: String
    public var bundleID: String
    public var version: String
    public var build: String
    /// Every name the app goes by: the file's name, CFBundleName, CFBundleDisplayName.
    /// Support folders are matched against these, exactly.
    public var names: [String]
    /// The Sparkle feed, if the app names one.
    public var feedURL: URL?
    public var hasStoreReceipt: Bool
}

/// Who signed an app.
public struct AppSignature: Sendable, Equatable {
    public var teamID: String?
    /// The organisation on the signing certificate: "Google LLC".
    public var organization: String?
    /// The certificate's own name: "Developer ID Application: Google LLC (EQHXZ8M8AV)".
    public var summary: String?

    public init(teamID: String? = nil, organization: String? = nil, summary: String? = nil) {
        self.teamID = teamID
        self.organization = organization
        self.summary = summary
    }
}

/// Reads app bundles. Nothing here changes anything or starts the app.
public enum AppBundleReader {
    /// The apps directly inside a folder. Links are skipped: macOS keeps Safari in
    /// /Applications as a link into a sealed system volume, and it is not ours to touch.
    public static func bundles(in folder: URL) -> [URL] {
        FSScan.children(folder)
            .filter { $0.pathExtension.lowercased() == "app" && FSScan.isFolder($0) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Every app below the Applications folders, however deep: suites keep theirs in a folder
    /// of their own ("Adobe Photoshop 2026", "Setapp"). Sauber lists only what is directly in
    /// the three folders, but what the others use must be left alone.
    public static func allBundles(_ env: SystemEnvironment) -> [URL] {
        var out: [URL] = []
        for root in ["/Applications", "~/Applications"] {
            FSScan.walk(env.expand(root)) { entry in
                guard entry.kind == .folder, entry.depth > 0 else { return .proceed }
                if entry.name.lowercased().hasSuffix(".app") {
                    out.append(entry.url)
                    return .skipChildren
                }
                return entry.depth >= 4 ? .skipChildren : .proceed
            }
        }
        return out
    }

    /// The bundle IDs of things that are installed but are not apps: preference panes, audio
    /// plug-ins, input methods, screen savers. Their files in ~/Library are in use too.
    public static func componentIDs(_ env: SystemEnvironment) -> [String] {
        let folders = [
            "PreferencePanes", "Input Methods", "Screen Savers", "QuickLook", "Services", "Internet Plug-Ins", "Extensions",
            "Audio/Plug-Ins/Components", "Audio/Plug-Ins/VST", "Audio/Plug-Ins/VST3", "Audio/Plug-Ins/HAL",
            "Application Support/Adobe/CEP/extensions",
        ]
        return ["~/Library/", "/Library/"].flatMap { library in
            folders.flatMap { FSScan.children(env.expand(library + $0)) }
        }
        .compactMap { info($0)?.bundleID }
    }

    /// The Info.plist of an app, or nil when it has none or names no bundle ID.
    public static func info(_ url: URL) -> AppBundleInfo? {
        guard let plist = infoDictionary(url), let id = clean(plist["CFBundleIdentifier"] as? String), !id.isEmpty else {
            return nil
        }
        let fileName = url.deletingPathExtension().lastPathComponent
        var names: [String] = []
        for candidate in [fileName, clean(plist["CFBundleName"] as? String), clean(plist["CFBundleDisplayName"] as? String)] {
            guard let n = candidate, !n.isEmpty, !names.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) else {
                continue
            }
            names.append(n)
        }
        let short = clean(plist["CFBundleShortVersionString"] as? String) ?? ""
        let build = clean(plist["CFBundleVersion"] as? String) ?? ""
        var feed: URL?
        if let raw = clean(plist["SUFeedURL"] as? String), let u = URL(string: raw), u.scheme?.lowercased() == "https", u.host != nil {
            feed = u
        }
        return AppBundleInfo(
            url: url, name: fileName, bundleID: id, version: short.isEmpty ? build : short, build: build,
            names: names, feedURL: feed,
            hasStoreReceipt: FSScan.exists(url.appendingPathComponent("Contents/_MASReceipt/receipt")))
    }

    /// An iPhone or iPad app from the App Store keeps its real bundle in "Wrapper".
    private static func infoDictionary(_ url: URL) -> [String: Any]? {
        var candidates = [url.appendingPathComponent("Contents/Info.plist")]
        let wrapper = url.appendingPathComponent("Wrapper")
        candidates += FSScan.children(wrapper)
            .filter { $0.pathExtension.lowercased() == "app" && FSScan.isFolder($0) }
            .map { $0.appendingPathComponent("Info.plist") }
        for file in candidates {
            guard let data = try? Data(contentsOf: file),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { continue }
            return plist
        }
        return nil
    }

    /// A string from a plist without stray spaces or invisible marks: some apps put a
    /// left-to-right mark in front of their name.
    static func clean(_ s: String?) -> String? {
        guard let s else { return nil }
        let scalars = s.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .format, .control, .privateUse, .unassigned, .surrogate: false
            default: true
            }
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - The signature

    /// Who signed the app, read with the Security framework. The signature is read, not
    /// verified: this is for showing a name, never for deciding what is safe.
    public static func signature(_ url: URL) -> AppSignature? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code) == errSecSuccess, let code else { return nil }
        var raw: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &raw) == errSecSuccess,
              let info = raw as? [String: Any]
        else { return nil }

        var signature = AppSignature(teamID: info[kSecCodeInfoTeamIdentifier as String] as? String)
        if let chain = info[kSecCodeInfoCertificates as String] as? [SecCertificate], let leaf = chain.first {
            signature.summary = SecCertificateCopySubjectSummary(leaf) as String?
            signature.organization = organization(of: leaf)
        }
        if signature.teamID == nil, signature.summary == nil { return nil }
        return signature
    }

    /// The "O" of a certificate's subject.
    private static func organization(of certificate: SecCertificate) -> String? {
        let keys = [kSecOIDX509V1SubjectName] as CFArray
        guard let values = SecCertificateCopyValues(certificate, keys, nil) as? [String: Any],
              let subject = values[kSecOIDX509V1SubjectName as String] as? [String: Any],
              let fields = subject[kSecPropertyKeyValue as String] as? [[String: Any]]
        else { return nil }
        for field in fields where (field[kSecPropertyKeyLabel as String] as? String) == (kSecOIDOrganizationName as String) {
            if let name = field[kSecPropertyKeyValue as String] as? String, !name.isEmpty { return name }
        }
        return nil
    }

    /// The name to show for whoever made the app.
    public static func vendor(bundleID: String, hasStoreReceipt: Bool, signature: AppSignature?) -> String {
        if isAppleID(bundleID) { return "Apple" }
        if let org = signature?.organization, !org.isEmpty, !isAppleSigner(org) { return shortCompany(org) }
        if let summary = signature?.summary, let name = developerName(inSummary: summary) { return shortCompany(name) }
        if hasStoreReceipt { return "Mac App Store" }
        return signature == nil ? "Unsigned" : "Unknown developer"
    }

    static func isAppleID(_ bundleID: String) -> Bool {
        bundleID.lowercased().hasPrefix("com.apple.")
    }

    private static func isAppleSigner(_ organization: String) -> Bool {
        organization == "Apple Inc." || organization == "Apple"
    }

    /// "Developer ID Application: Google LLC (EQHXZ8M8AV)" → "Google LLC".
    static func developerName(inSummary summary: String) -> String? {
        guard let colon = summary.range(of: ": ") else { return nil }
        var name = String(summary[colon.upperBound...])
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards) {
            name = String(name[..<open.lowerBound])
        }
        return name.isEmpty ? nil : name
    }

    /// "Google LLC" → "Google", "Tailscale Inc." → "Tailscale". The legal form says nothing
    /// a reader needs.
    static func shortCompany(_ name: String) -> String {
        let suffixes = [
            ", Inc.", " Inc.", ", Inc", " Inc", ", LLC", " LLC", ", L.L.C.", " L.L.C.", ", Ltd.", " Ltd.", " Ltd",
            " Limited", " GmbH", " Corporation", " Corp.", " B.V.", " AG", " S.A.", " Pty Ltd", " AB", " Oy",
        ]
        var out = name.trimmingCharacters(in: .whitespaces)
        for suffix in suffixes where out.count > suffix.count + 1 && out.lowercased().hasSuffix(suffix.lowercased()) {
            out = String(out.dropLast(suffix.count))
            break
        }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
    }

    // MARK: - Spotlight

    /// When the app was last opened, as Spotlight recorded it. Nil when it never was, or
    /// when Spotlight does not index the volume.
    public static func lastUsed(_ url: URL) -> Date? {
        spotlightDate(url, kMDItemLastUsedDate)
    }

    /// When the app arrived on this Mac: Spotlight's "date added", or failing that the
    /// bundle's creation date.
    public static func dateAdded(_ url: URL) -> Date? {
        if let d = spotlightDate(url, kMDItemDateAdded) { return d }
        return (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }

    private static func spotlightDate(_ url: URL, _ attribute: CFString) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, attribute) as? Date
    }

    /// Whether macOS knows an app with this bundle ID anywhere: other folders, other
    /// volumes, inside other apps.
    public static func isRegistered(_ bundleID: String) -> Bool {
        guard let found = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue() as? [URL] else {
            return false
        }
        return !found.isEmpty
    }
}
