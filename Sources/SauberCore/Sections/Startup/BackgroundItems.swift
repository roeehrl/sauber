import Foundation

/// One entry of the system's record of login and background items, as `sfltool dumpbtm`
/// prints it. This is what System Settings, Login Items shows.
public struct BackgroundItemRecord: Sendable, Equatable {
    /// The user the record belongs to. -2 stands for every user.
    public var uid: Int?
    public var uuid: String?
    public var name: String?
    public var developerName: String?
    public var teamID: String?
    /// "app", "login item", "agent", "daemon", "legacy agent", "legacy daemon", "developer".
    public var type: String
    public var typeCode: UInt64?
    public var flags: [String]
    /// "enabled" or "disabled", "allowed" or "disallowed", "visible", "notified".
    public var disposition: [String]
    /// A number for the type, a dot, then the label or bundle ID: "8.com.example.agent".
    public var identifier: String
    /// A file URL, or a path inside the parent app: "Contents/Library/LoginItems/Helper.app/".
    public var url: String?
    public var executablePath: String?
    public var bundleID: String?
    public var parentIdentifier: String?
    public var embeddedIdentifiers: [String]
    public var associatedBundleIDs: [String]

    public init(
        uid: Int? = nil, uuid: String? = nil, name: String? = nil, developerName: String? = nil, teamID: String? = nil,
        type: String = "", typeCode: UInt64? = nil, flags: [String] = [], disposition: [String] = [],
        identifier: String = "", url: String? = nil, executablePath: String? = nil, bundleID: String? = nil,
        parentIdentifier: String? = nil, embeddedIdentifiers: [String] = [], associatedBundleIDs: [String] = []
    ) {
        self.uid = uid
        self.uuid = uuid
        self.name = name
        self.developerName = developerName
        self.teamID = teamID
        self.type = type
        self.typeCode = typeCode
        self.flags = flags
        self.disposition = disposition
        self.identifier = identifier
        self.url = url
        self.executablePath = executablePath
        self.bundleID = bundleID
        self.parentIdentifier = parentIdentifier
        self.embeddedIdentifiers = embeddedIdentifiers
        self.associatedBundleIDs = associatedBundleIDs
    }

    public var isLoginItem: Bool { type.contains("login item") }
    public var isAgent: Bool { type.contains("agent") }
    public var isDaemon: Bool { type.contains("daemon") }
    /// A launchd property list in one of the Library folders, not one bundled in an app.
    public var isLegacy: Bool { type.contains("legacy") || flags.contains { $0.contains("legacy") } }

    /// The switch in System Settings is on, and the Mac's owner has not blocked the item.
    public var isOn: Bool {
        disposition.contains("enabled") && !disposition.contains("disallowed")
    }

    /// The label or bundle ID: the identifier without its leading type number.
    public var label: String {
        guard let dot = identifier.firstIndex(of: "."), Int(identifier[..<dot]) != nil else { return identifier }
        return String(identifier[identifier.index(after: dot)...])
    }

    /// The URL as a path. Nil when it is relative to the parent app.
    public var absolutePath: String? {
        guard let url, url.hasPrefix("file://") else { return nil }
        guard let parsed = URL(string: url), parsed.isFileURL else { return nil }
        let path = parsed.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// The URL as a path inside the parent app, when it is one.
    public var relativePath: String? {
        guard let url, !url.isEmpty, !url.contains("://"), !url.hasPrefix("/") else { return nil }
        let decoded = url.removingPercentEncoding ?? url
        return decoded.hasSuffix("/") ? String(decoded.dropLast()) : decoded
    }
}

/// Reads the text of `sfltool dumpbtm`.
///
/// The dump has one block per user, and one numbered entry per item:
///
///     ========================
///      Records for UID 501 : 3F2504E0-4F89-11D3-9A0C-0305E82C3301
///     ========================
///
///      Items:
///
///      #1:
///                      UUID: 0D6A7C2B-…
///                      Name: Stats
///            Developer Name: Serhiy Mytrovtsiy
///           Team Identifier: RP2S87B72W
///                      Type: app (0x2)
///                     Flags: [  ] (0)
///               Disposition: [enabled, allowed, visible, notified] (0xb)
///                Identifier: 2.eu.exelban.Stats
///                       URL: file:///Applications/Stats.app/
///                Generation: 4
///         Bundle Identifier: eu.exelban.Stats
///       Embedded Item Identifiers:
///         #1: 4.eu.exelban.Stats.LaunchAtLogin
///
/// The parser is forgiving: keys it does not know are skipped, and "(null)" is no value.
public enum BackgroundItemsParser {
    public static func parse(_ text: String) -> [BackgroundItemRecord] {
        var records: [BackgroundItemRecord] = []
        var current: BackgroundItemRecord?
        var uid: Int?
        // The key of a list that continues on the following "#n: value" lines.
        var listKey: String?

        func finish() {
            if let record = current, !record.identifier.isEmpty || record.name != nil {
                records.append(record)
            }
            current = nil
            listKey = nil
        }

        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if let range = line.range(of: "Records for UID ") {
                finish()
                let rest = line[range.upperBound...]
                uid = Int(rest.prefix { $0 == "-" || $0.isNumber })
                continue
            }
            if line.hasPrefix("#"), line.hasSuffix(":"), Int(line.dropFirst().dropLast()) != nil {
                finish()
                current = BackgroundItemRecord(uid: uid)
                continue
            }
            guard current != nil else { continue }

            if line.hasPrefix("#"), let colon = line.range(of: ": "), Int(line[line.index(after: line.startIndex)..<colon.lowerBound]) != nil {
                let value = String(line[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
                if listKey == "Embedded Item Identifiers", !value.isEmpty { current?.embeddedIdentifiers.append(value) }
                continue
            }

            let key: String, value: String
            if let colon = line.range(of: ": ") {
                key = String(line[..<colon.lowerBound]).trimmingCharacters(in: .whitespaces)
                value = String(line[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
            } else if line.hasSuffix(":") {
                key = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
                value = ""
            } else {
                continue
            }
            listKey = value.isEmpty ? key : nil
            let text: String? = value.isEmpty || value == "(null)" ? nil : value

            switch key {
            case "UUID": current?.uuid = text
            case "Name": current?.name = text
            case "Developer Name": current?.developerName = text
            case "Team Identifier": current?.teamID = text
            case "Type":
                let (name, code) = nameAndCode(value)
                current?.type = name
                current?.typeCode = code
            case "Flags": current?.flags = bracketed(value)
            case "Disposition": current?.disposition = bracketed(value)
            case "Identifier": current?.identifier = text ?? ""
            case "URL": current?.url = text
            case "Executable Path": current?.executablePath = text
            case "Bundle Identifier": current?.bundleID = text
            case "Parent Identifier": current?.parentIdentifier = text
            case "Assoc. Bundle IDs": current?.associatedBundleIDs = bracketed(value)
            default: break
            }
        }
        finish()
        return records
    }

    /// "legacy agent (0x10008)" → ("legacy agent", 0x10008)
    private static func nameAndCode(_ value: String) -> (String, UInt64?) {
        guard let open = value.range(of: " (", options: .backwards), value.hasSuffix(")") else { return (value, nil) }
        let name = String(value[..<open.lowerBound])
        var digits = String(value[open.upperBound...].dropLast())
        var radix = 10
        if digits.hasPrefix("0x") {
            digits = String(digits.dropFirst(2))
            radix = 16
        }
        return (name, UInt64(digits, radix: radix))
    }

    /// "[enabled, allowed, visible, notified] (0xb)" → ["enabled", "allowed", "visible", "notified"]
    private static func bracketed(_ value: String) -> [String] {
        guard let open = value.firstIndex(of: "["), let close = value.lastIndex(of: "]"), open < close else { return [] }
        return value[value.index(after: open)..<close]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
