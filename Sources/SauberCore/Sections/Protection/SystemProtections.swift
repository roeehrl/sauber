import Foundation

/// One of the protections built into macOS and whether it is on.
public struct SystemProtection: Sendable, Codable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case gatekeeper, systemIntegrity, fileVault, securityUpdates, firewall
    }

    public enum State: String, Codable, Sendable {
        case on, off
        /// The check could not be run or its answer was not understood.
        case unknown
    }

    public var kind: Kind
    public var state: State
    /// Something worth adding: "Encryption in progress".
    public var note: String?

    public var id: String { kind.rawValue }

    public init(_ kind: Kind, _ state: State, note: String? = nil) {
        self.kind = kind
        self.state = state
        self.note = note
    }

    public var title: String {
        switch kind {
        case .gatekeeper: "Gatekeeper"
        case .systemIntegrity: L("System Integrity Protection")
        case .fileVault: "FileVault"
        case .securityUpdates: L("Security updates")
        case .firewall: L("Firewall")
        }
    }

    /// What it does, for the row's tooltip.
    public var explanation: String {
        switch kind {
        case .gatekeeper: L("Lets only apps from the App Store and known developers open without asking.")
        case .systemIntegrity: L("Stops anything, even an administrator, from changing macOS itself. It can only be changed from macOS Recovery.")
        case .fileVault: L("Encrypts the startup disk, so its contents cannot be read without your password.")
        case .securityUpdates: L("Installs Apple’s security responses and malware rules as soon as they are released.")
        case .firewall: L("Blocks incoming connections that apps on this Mac did not ask for.")
        }
    }

    /// The pane of System Settings where it is changed. System Integrity Protection has none.
    public var settingsURL: String? {
        switch kind {
        case .gatekeeper: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Security"
        case .systemIntegrity: nil
        case .fileVault: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?FileVault"
        case .securityUpdates: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension"
        case .firewall: "x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall"
        }
    }

    /// The command or file the answer came from, shown as the row's evidence.
    public var evidence: String {
        switch kind {
        case .gatekeeper: "spctl --status"
        case .systemIntegrity: "csrutil status"
        case .fileVault: "fdesetup status"
        case .securityUpdates: "/Library/Preferences/com.apple.SoftwareUpdate.plist"
        case .firewall: "socketfilterfw --getglobalstate"
        }
    }
}

/// Reads what macOS's own tools print about each protection.
public enum SystemProtectionParser {
    /// `spctl --status`: "assessments enabled" or "assessments disabled".
    public static func gatekeeper(_ output: String) -> SystemProtection.State {
        let text = output.lowercased()
        if text.contains("assessments enabled") { return .on }
        if text.contains("assessments disabled") { return .off }
        return .unknown
    }

    /// `csrutil status`: "System Integrity Protection status: enabled."
    /// A custom configuration has parts switched off, so it does not count as on.
    public static func systemIntegrity(_ output: String) -> (state: SystemProtection.State, note: String?) {
        guard let line = output.split(separator: "\n").first(where: { $0.lowercased().contains("system integrity protection status") }) else {
            return (.unknown, nil)
        }
        let text = line.lowercased()
        if text.contains("custom configuration") { return (.off, L("Custom configuration")) }
        if text.contains("status: enabled") { return (.on, nil) }
        if text.contains("status: disabled") { return (.off, nil) }
        return (.unknown, nil)
    }

    /// `fdesetup status`: "FileVault is On.", "FileVault is Off.", and a line about progress
    /// while the disk is being encrypted or decrypted.
    public static func fileVault(_ output: String) -> (state: SystemProtection.State, note: String?) {
        let text = output.lowercased()
        if text.contains("decryption in progress") { return (.off, L("Decryption in progress")) }
        if text.contains("encryption in progress") { return (.on, L("Encryption in progress")) }
        if text.contains("filevault is on") { return (.on, nil) }
        if text.contains("filevault is off") { return (.off, nil) }
        return (.unknown, nil)
    }

    /// `socketfilterfw --getglobalstate`: "Firewall is enabled. (State = 1)".
    /// State 0 is off, 1 is on, 2 is on and blocking all incoming connections.
    public static func firewall(_ output: String) -> SystemProtection.State {
        let text = output.lowercased()
        if let range = text.range(of: "state = ") {
            let digits = text[range.upperBound...].prefix { $0.isNumber }
            if let n = Int(digits) { return n == 0 ? .off : .on }
        }
        if text.contains("firewall is disabled") { return .off }
        if text.contains("firewall is enabled") || text.contains("block all") { return .on }
        return .unknown
    }

    /// The SoftwareUpdate preferences. Security responses and system files install on their
    /// own unless one of these switches was turned off; a missing key means on.
    public static func securityUpdates(_ preferences: [String: Any]) -> SystemProtection.State {
        for key in ["AutomaticCheckEnabled", "ConfigDataInstall", "CriticalUpdateInstall"] {
            if let value = preferences[key] as? Bool, !value { return .off }
        }
        return .on
    }
}

/// Asks macOS about each protection. Every tool it runs only prints a status.
public struct SystemProtectionReader: Sendable {
    public let env: SystemEnvironment

    public init(env: SystemEnvironment) {
        self.env = env
    }

    /// The five protections in the order the screen lists them. One that cannot be checked
    /// is reported as unknown; it is never assumed to be on.
    public func read() async -> [SystemProtection] {
        guard !env.isDemo else { return SystemProtection.Kind.allCases.map { SystemProtection($0, .unknown) } }
        async let gatekeeper = output(env.tool("spctl"), ["--status"])
        async let integrity = output(env.tool("csrutil"), ["status"])
        async let vault = output(env.tool("fdesetup"), ["status"])
        async let firewall = output(executable("/usr/libexec/ApplicationFirewall/socketfilterfw"), ["--getglobalstate"])

        let sip = await integrity.map(SystemProtectionParser.systemIntegrity) ?? (.unknown, nil)
        let fde = await vault.map(SystemProtectionParser.fileVault) ?? (.unknown, nil)
        return [
            SystemProtection(.gatekeeper, await gatekeeper.map(SystemProtectionParser.gatekeeper) ?? .unknown),
            SystemProtection(.systemIntegrity, sip.state, note: sip.note),
            SystemProtection(.fileVault, fde.state, note: fde.note),
            SystemProtection(.securityUpdates, securityUpdates()),
            SystemProtection(.firewall, await firewall.map(SystemProtectionParser.firewall) ?? .unknown),
        ]
    }

    private func securityUpdates() -> SystemProtection.State {
        let file = env.expand("/Library/Preferences/com.apple.SoftwareUpdate.plist")
        guard let data = try? Data(contentsOf: file),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return .unknown }
        return SystemProtectionParser.securityUpdates(plist)
    }

    private func executable(_ path: String) -> URL? {
        let url = env.expand(path)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    /// What a status tool printed, or nil if it is missing, failed or took too long.
    private func output(_ tool: URL?, _ arguments: [String]) async -> String? {
        guard let tool, let out = try? await ProcessRunner.run(tool, arguments, timeout: 10) else { return nil }
        // Some of these tools report on stderr; read both.
        let text = out.text + out.errorText
        return text.isEmpty ? nil : text
    }
}
