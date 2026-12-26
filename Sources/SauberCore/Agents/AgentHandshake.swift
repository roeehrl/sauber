import Foundation

/// What Sauber tells an agent's client about itself: how to work with it, and its tools.
/// The app writes this down when it starts to listen, so the relay can introduce Sauber
/// without opening it. Clients ask for it each time they start, and most never go further.
public struct AgentCatalogue: Codable, Sendable, Equatable {
    public var version: String
    public var instructions: String
    /// The tools as `tools/list` gives them.
    public var tools: [JSON]

    public init(version: String = AppInfo.version, instructions: String, tools: [JSON]) {
        self.version = version
        self.instructions = instructions
        self.tools = tools
    }
}

/// The part of the Model Context Protocol that is about getting acquainted. The relay and the
/// app both answer it from here.
///
/// Two generations of the protocol are spoken. Since 2026-07-28 every request says which
/// version it speaks and what the client can do, and there is no opening. Before that a
/// connection opened with `initialize`. Both may be used on one connection.
public struct AgentHandshake: Sendable {
    public static let version = "2026-07-28"
    public static let olderVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    static let versionKey = "io.modelcontextprotocol/protocolVersion"
    static let capabilitiesKey = "io.modelcontextprotocol/clientCapabilities"
    static let clientKey = "io.modelcontextprotocol/clientInfo"
    static let serverKey = "io.modelcontextprotocol/serverInfo"

    public let catalogue: AgentCatalogue

    public init(catalogue: AgentCatalogue) {
        self.catalogue = catalogue
    }

    /// A request that cannot be answered, by the protocol's own numbers.
    public struct Fault: Error, Sendable, Equatable {
        public var code: Int64
        public var message: String
        public var data: JSON?

        public init(_ code: Int64, _ message: String, data: JSON? = nil) {
            self.code = code
            self.message = message
            self.data = data
        }
    }

    // MARK: - Reading a request

    /// Whether a request speaks the newer protocol, after checking what that asks of it.
    public static func isCurrent(_ message: JSON) throws(Fault) -> Bool {
        let meta = message["params"]?["_meta"]
        guard let spoken = meta?[versionKey] else {
            if message["method"]?.string == "server/discover" {
                throw Fault(-32602, "params._meta needs \(versionKey) and \(capabilitiesKey)")
            }
            return false
        }
        guard spoken.string == version else {
            throw Fault(-32022, "Unsupported protocol version", data: ["supported": [.string(version)], "requested": spoken])
        }
        guard meta?[capabilitiesKey]?.object != nil else {
            throw Fault(-32602, "params._meta needs \(capabilitiesKey)")
        }
        return true
    }

    /// The name the client gives itself, in either generation.
    public static func clientName(_ message: JSON) -> String? {
        let params = message["params"]
        let info = message["method"]?.string == "initialize" ? params?["clientInfo"] : params?["_meta"]?[clientKey]
        return info?["title"]?.string ?? info?["name"]?.string
    }

    // MARK: - Answering

    /// The answer to a request that is only about getting acquainted, or nil when the message
    /// is something else.
    public func answer(_ message: JSON) -> JSON? {
        guard let id = message["id"], let method = message["method"]?.string,
              ["initialize", "server/discover", "tools/list", "ping"].contains(method)
        else { return nil }
        do throws(Fault) {
            let isCurrent = try Self.isCurrent(message)
            switch method {
            case "initialize": return Self.result(id, opening(message), isCurrent: false)
            case "server/discover": return Self.result(id, discovery, isCurrent: true)
            case "tools/list": return Self.result(id, list(isCurrent: isCurrent), isCurrent: isCurrent)
            default:
                guard !isCurrent else { throw Fault(-32601, "There is no method ping in this version") }
                return Self.result(id, [:], isCurrent: false)
            }
        } catch {
            return Self.error(id, error)
        }
    }

    private func opening(_ message: JSON) -> JSON {
        let asked = message["params"]?["protocolVersion"]?.string ?? ""
        return [
            "protocolVersion": .string(Self.olderVersions.contains(asked) ? asked : Self.olderVersions[0]),
            "capabilities": ["tools": [:]], "serverInfo": Self.server, "instructions": .string(catalogue.instructions),
        ]
    }

    private var discovery: JSON {
        [
            "supportedVersions": [.string(Self.version)], "capabilities": ["tools": [:]],
            "instructions": .string(catalogue.instructions), "ttlMs": 300_000, "cacheScope": "public",
        ]
    }

    private func list(isCurrent: Bool) -> JSON {
        var out: [String: JSON] = ["tools": .array(catalogue.tools)]
        if isCurrent {
            out["ttlMs"] = 300_000
            out["cacheScope"] = "public"
        }
        return .object(out)
    }

    static var server: JSON { ["name": "sauber", "title": "Sauber", "version": .string(AppInfo.version)] }

    /// A result as the request's generation of the protocol wants it.
    public static func result(_ id: JSON, _ result: JSON, isCurrent: Bool) -> JSON {
        var result = result
        if isCurrent { result = result.adding(["resultType": "complete", "_meta": [serverKey: server]]) }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    public static func error(_ id: JSON, _ fault: Fault) -> JSON {
        ["jsonrpc": "2.0", "id": id, "error": .fields(["code": .int(fault.code), "message": .string(fault.message), "data": fault.data])]
    }
}
