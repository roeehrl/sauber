import Foundation

/// The programs whose agents Sauber can connect by itself. Each keeps a list of servers to
/// start; connecting one adds `sauber mcp` to that list, and nothing else in it changes.
public enum AgentClient: String, Sendable, CaseIterable, Identifiable {
    case claudeCode, claudeDesktop, codex, cursor

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .claudeDesktop: "Claude"
        case .codex: "Codex"
        case .cursor: "Cursor"
        }
    }

    /// The command that keeps the list, for clients that have one.
    fileprivate var tool: String? {
        switch self {
        case .claudeCode: "claude"
        case .codex: "codex"
        case .claudeDesktop, .cursor: nil
        }
    }

    fileprivate func list(_ home: URL) -> URL {
        switch self {
        case .claudeCode: home.appendingPathComponent(".claude.json")
        case .claudeDesktop: home.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
        case .codex: home.appendingPathComponent(".codex/config.toml")
        case .cursor: home.appendingPathComponent(".cursor/mcp.json")
        }
    }

    /// The folder that is there once the client was used.
    fileprivate func folder(_ home: URL) -> URL {
        self == .claudeCode ? home.appendingPathComponent(".claude") : list(home).deletingLastPathComponent()
    }
}

/// Connects and disconnects clients.
public struct AgentClients: Sendable {
    public enum State: Sendable, Equatable {
        /// The client is not on this Mac.
        case missing
        case notConnected
        case connected
        /// Connected to a Sauber in another place, such as one that was moved since.
        case elsewhere(String)
    }

    static let name = "sauber"

    let env: SystemEnvironment
    /// The `sauber` command inside this app.
    public let command: URL?
    private let run: @Sendable (URL, [String]) async throws -> ProcessOutput

    public init(env: SystemEnvironment, command: URL? = AgentClients.bundledCommand) {
        self.init(env: env, command: command) { tool, arguments in
            try await ProcessRunner.run(tool, arguments, timeout: 30)
        }
    }

    init(env: SystemEnvironment, command: URL?, run: @escaping @Sendable (URL, [String]) async throws -> ProcessOutput) {
        self.env = env
        self.command = command
        self.run = run
    }

    public static var bundledCommand: URL? { AppInfo.appBundleURL?.appendingPathComponent("Contents/Resources/bin/sauber") }

    public func state(of client: AgentClient) -> State {
        let fm = FileManager.default
        guard fm.fileExists(atPath: client.folder(env.home).path) || client.tool.flatMap(env.tool) != nil else { return .missing }
        guard let there = commandInList(of: client) else { return .notConnected }
        return command == nil || there == command?.path ? .connected : .elsewhere(there)
    }

    /// The program the client starts for Sauber now.
    private func commandInList(of client: AgentClient) -> String? {
        guard let data = try? Data(contentsOf: client.list(env.home)) else { return nil }
        if client == .codex {
            // TOML, of which only this one table matters: [mcp_servers.sauber] command = "…"
            var isInside = false
            for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                let line = line.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("[") {
                    isInside = line == "[mcp_servers.\(Self.name)]" || line == "[mcp_servers.\"\(Self.name)\"]"
                } else if isInside, line.hasPrefix("command"), let equals = line.firstIndex(of: "=") {
                    return line[line.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                }
            }
            return nil
        }
        return JSON.parse(data)?["mcpServers"]?[Self.name]?["command"]?.string
    }

    public func connect(_ client: AgentClient) async throws {
        guard let command else { throw AgentLinkError(L("This Sauber is not inside Sauber.app, so there is no command to connect")) }
        if let tool = client.tool {
            guard let program = env.tool(tool) else { throw AgentLinkError(L("The \(tool) command was not found. Add Sauber with the lines below")) }
            // Its own command does not replace an entry.
            if case .elsewhere = state(of: client) { try await disconnect(client) }
            let scope = client == .claudeCode ? ["--scope", "user"] : []
            try check(try await run(program, ["mcp", "add"] + scope + [Self.name, "--", command.path, "mcp"]), tool)
        } else {
            try edit(client.list(env.home)) { servers in
                servers[Self.name] = ["command": command.path, "args": ["mcp"]] as [String: Any]
            }
        }
    }

    public func disconnect(_ client: AgentClient) async throws {
        if let tool = client.tool {
            guard let program = env.tool(tool) else { throw AgentLinkError(L("The \(tool) command was not found")) }
            let scope = client == .claudeCode ? ["--scope", "user"] : []
            try check(try await run(program, ["mcp", "remove"] + scope + [Self.name]), tool)
        } else {
            try edit(client.list(env.home)) { $0[Self.name] = nil }
        }
    }

    private func check(_ output: ProcessOutput, _ tool: String) throws {
        guard !output.ok else { return }
        let said = [output.errorText, output.text].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        let words = said ?? L("status \(String(output.status))")
        throw AgentLinkError(L("\(tool) said: \(words)"))
    }

    /// Changes the servers in a list that is JSON. A list that cannot be read is left alone,
    /// and what was there is kept beside it.
    private func edit(_ link: URL, _ change: (inout [String: Any]) -> Void) throws {
        let file = link.resolvingSymlinksInPath()
        var whole: [String: Any] = [:]
        if let data = try? Data(contentsOf: file), !data.isEmpty {
            guard let read = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  read["mcpServers"] == nil || read["mcpServers"] is [String: Any]
            else { throw AgentLinkError(L("\(env.display(file)) is not in the form Sauber knows, so it was left alone")) }
            whole = read
            try data.write(to: file.appendingPathExtension("before-sauber"), options: .atomic)
        }
        var servers = whole["mcpServers"] as? [String: Any] ?? [:]
        change(&servers)
        whole["mcpServers"] = servers
        let data = try JSONSerialization.data(withJSONObject: whole, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // These lists can hold other servers' keys: they stay as closed as they were.
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]) ?? 0o600
        try data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
        let kept = file.appendingPathExtension("before-sauber")
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: kept.path)
    }

    /// The lines for a client Sauber does not know, in the form most of them take.
    public var snippet: String {
        let path = command?.path ?? "/Applications/Sauber.app/Contents/Resources/bin/sauber"
        return """
            {
              "mcpServers": {
                "sauber": { "command": "\(path)", "args": ["mcp"] }
              }
            }
            """
    }
}
