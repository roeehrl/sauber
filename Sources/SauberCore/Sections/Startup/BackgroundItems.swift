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
    /// "app", "user item", "login item", "agent", "daemon", "developer" and a few more, with
    /// words such as "legacy", "curated" or "managed" in front: "curated legacy daemon".
    public var type: String
    public var typeCode: UInt64?
    public var flags: [String]
    /// "enabled" or "disabled", "allowed" or "disallowed", "visible", "notified".
    public var disposition: [String]
    /// The same as bits: 1 enabled, 2 allowed, 4 hidden, 8 notified.
    public var dispositionCode: UInt64?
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
        dispositionCode: UInt64? = nil,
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
        self.dispositionCode = dispositionCode
        self.identifier = identifier
        self.url = url
        self.executablePath = executablePath
        self.bundleID = bundleID
        self.parentIdentifier = parentIdentifier
        self.embeddedIdentifiers = embeddedIdentifiers
        self.associatedBundleIDs = associatedBundleIDs
    }

    /// A helper inside an app that opens at login.
    public var isLoginItem: Bool { isType("login item", 0x4) }
    public var isAgent: Bool { isType("agent", 0x8) }
    public var isDaemon: Bool { isType("daemon", 0x10) }
    public var isApp: Bool { isType("app", 0x2) }
    /// Something the user added to "Open at Login" that is not an app: a document, a server.
    public var isUserItem: Bool { isType("user item", 0x1) }
    public var isDeveloper: Bool { isType("developer", 0x20) }
    /// A launchd property list in one of the Library folders, not one bundled in an app.
    public var isLegacy: Bool {
        type.contains("legacy") || flags.contains { $0.contains("legacy") } || (typeCode ?? 0) & 0x10000 != 0
    }

    /// By the type's name, or by its number when the name is one Sauber does not know.
    private func isType(_ name: String, _ bit: UInt64) -> Bool {
        if let known = Self.baseType(type) { return known == name }
        return (typeCode ?? 0) & 0xFFFF == bit
    }

    /// The types macOS 27 prints. Those that do not start anything (Spotlight importers,
    /// Quick Look, input methods) are known so they are not mistaken for damage.
    private static let baseTypes = [
        "user item", "login item", "app", "developer", "agent", "daemon", "spotlight", "dock tile", "smart card",
        "color picker", "input method", "quicklook", "background tasks", "background app refresh",
    ]

    /// "curated legacy daemon" → "daemon"
    private static func baseType(_ type: String) -> String? {
        baseTypes.first { type == $0 || type.hasSuffix(" " + $0) }
    }

    /// The entry says what it is and has an identifier. One that does not is counted and
    /// reported by the scanner.
    public var isUnderstood: Bool {
        guard !identifier.isEmpty else { return false }
        return Self.baseType(type) != nil || [0x1, 0x2, 0x4, 0x8, 0x10, 0x20].contains((typeCode ?? 0) & 0xFFFF)
    }

    /// Registered to start. The record of an app that only carries other items is "disabled".
    public var isEnabled: Bool {
        if disposition.contains("disabled") { return false }
        if disposition.contains("enabled") { return true }
        return dispositionCode.map { $0 & 0x1 != 0 } ?? true
    }

    /// The user has not switched it off in System Settings.
    public var isAllowed: Bool {
        if disposition.contains("disallowed") { return false }
        if disposition.contains("allowed") { return true }
        return dispositionCode.map { $0 & 0x2 != 0 } ?? true
    }

    /// It will start on its own.
    public var isOn: Bool { isEnabled && isAllowed }

    /// It belongs under "Open at Login": a login helper, or an app or another thing that is
    /// itself set to open. Every app with a background item has a record too, but one that
    /// is not enabled does not open at login.
    public var opensAtLogin: Bool { isLoginItem || ((isApp || isUserItem) && isEnabled) }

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
/// The keys, types and disposition words are the ones in macOS 27's own formatter
/// (BackgroundTaskManagement.framework and its daemon). The parser is forgiving: keys it does
/// not know are skipped, "(null)" is no value, and an entry it can make nothing of is still
/// returned, with `isUnderstood` false, so that it can be reported.
public enum BackgroundItemsParser {
    /// The text has the shape of a dump at all. A different format, or an error message
    /// printed with a good exit status, must not read as "no login items".
    public static func looksLikeADump(_ text: String) -> Bool {
        text.contains("Records for UID ") || parse(text).contains(where: \.isUnderstood)
    }

    public static func parse(_ text: String) -> [BackgroundItemRecord] {
        var records: [BackgroundItemRecord] = []
        var current: BackgroundItemRecord?
        var uid: Int?
        // The key of a list that continues on the following "#n: value" lines.
        var listKey: String?

        func finish() {
            if let record = current { records.append(record) }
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
            if line.hasSuffix(":"), let hash = line.lastIndex(of: "#"), !line[..<hash].contains(":"),
               Int(line[line.index(after: hash)...].dropLast()) != nil {
                finish()
                current = BackgroundItemRecord(uid: uid)
                continue
            }
            // What follows the items of one user.
            if line == "Items:" || line.hasPrefix("MDM Payload UUIDs") || line.hasPrefix("=====") {
                finish()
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
            case "Disposition":
                current?.disposition = bracketed(value)
                current?.dispositionCode = nameAndCode(value).1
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
        guard let open = value.range(of: "(", options: .backwards), value.hasSuffix(")") else { return (value, nil) }
        let name = value[..<open.lowerBound].trimmingCharacters(in: .whitespaces)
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
        guard let open = value.firstIndex(of: "[") else { return [] }
        let close = value.lastIndex(of: "]") ?? value.endIndex
        guard open < close else { return [] }
        return value[value.index(after: open)..<close]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
