import Foundation
import SauberCore

/// Something an agent can have Sauber do. Agents see the name, the effect, the sentence and
/// the parameters; what it does ends in the same model action as the button in the window.
struct AgentCommand {
    enum Effect: String {
        /// Changes nothing.
        case read = "READ"
        /// Changes something that can be taken back.
        case write = "WRITE"
        /// Cannot be taken back, or changes a setting. Needs `confirm: true`.
        case danger = "DANGER"
    }

    /// "clean.preview"
    let name: String
    let effect: Effect
    /// One sentence an agent can choose by.
    let summary: String
    let params: [AgentParam]
    /// The model functions it stands for, for the parity test: "SystemJunkModel.scan".
    let covers: [String]
    /// Where in the window its work and its result can be seen.
    let shows: @MainActor (AgentCall) -> AgentPlaceHint?
    let run: @MainActor (AgentCall) async throws -> JSON

    init(
        _ name: String, _ effect: Effect, _ summary: String, _ params: [AgentParam] = [], covers: [String] = [],
        shows: @escaping @MainActor (AgentCall) -> AgentPlaceHint? = { _ in nil }, run: @escaping @MainActor (AgentCall) async throws -> JSON
    ) {
        self.name = name
        self.effect = effect
        self.summary = summary
        self.params = params
        self.covers = covers
        self.shows = shows
        self.run = run
    }

    var group: String { String(name.prefix { $0 != "." }) }

    /// The parameters as a JSON Schema.
    var schema: JSON {
        var all = params
        if effect == .danger { all.append(.confirm) }
        return AgentParam.schema(all)
    }
}

/// One parameter of a command or a tool.
struct AgentParam {
    enum Kind {
        case text, integer, flag
        /// A list of texts.
        case texts
        /// One of these words.
        case choice([String])
        /// An object of any shape: the arguments of another command.
        case object
        /// A list of objects.
        case objects(JSON)
    }

    let name: String
    let kind: Kind
    let note: String
    let isRequired: Bool

    init(_ name: String, _ kind: Kind, _ note: String, required: Bool = false) {
        self.name = name
        self.kind = kind
        self.note = note
        self.isRequired = required
    }

    static let confirm = AgentParam("confirm", .flag, "Must be true. This cannot be taken back, or it changes a setting. Ask the person first unless they asked for exactly this.")
    static let limit = AgentParam("limit", .integer, "How many rows at most (default 20, no more than 50).")
    static let offset = AgentParam("offset", .integer, "How many rows to skip, for the next page.")

    static func schema(_ params: [AgentParam]) -> JSON {
        var fields: [String: JSON] = [:]
        for param in params { fields[param.name] = param.schema }
        var out: [String: JSON] = ["type": "object", "properties": .object(fields), "additionalProperties": false]
        let required = params.filter(\.isRequired).map(\.name)
        if !required.isEmpty { out["required"] = .strings(required) }
        return .object(out)
    }

    private var schema: JSON {
        var out: [String: JSON] = switch kind {
        case .text: ["type": "string"]
        case .integer: ["type": "integer"]
        case .flag: ["type": "boolean"]
        case .texts: ["type": "array", "items": ["type": "string"]]
        case .choice(let words): ["type": "string", "enum": .strings(words)]
        case .object: ["type": "object"]
        case .objects(let item): ["type": "array", "items": item]
        }
        out["description"] = .string(note)
        return .object(out)
    }

    /// Says what is wrong with a value, or nil when it fits.
    private func problem(with value: JSON) -> String? {
        switch kind {
        case .text: value.string == nil ? "\(name) must be a text" : nil
        case .integer: value.int == nil ? "\(name) must be a whole number" : nil
        case .flag: value.bool == nil ? "\(name) must be true or false" : nil
        case .texts: value.array.map { $0.allSatisfy { $0.string != nil } } == true ? nil : "\(name) must be a list of texts"
        case .choice(let words):
            value.string.map(words.contains) == true ? nil : "\(name) must be one of: \(words.joined(separator: ", "))"
        case .object: value.object == nil ? "\(name) must be an object" : nil
        case .objects: value.array.map { $0.allSatisfy { $0.object != nil } } == true ? nil : "\(name) must be a list of objects"
        }
    }

    /// Checks arguments against a parameter list and names the first thing that is wrong.
    static func check(_ args: [String: JSON], against params: [AgentParam]) throws(AgentRefusal) {
        let known = params.map(\.name)
        if let stranger = args.keys.sorted().first(where: { !known.contains($0) }) {
            throw .badRequest("There is no parameter \"\(stranger)\". " + (known.isEmpty ? "This takes none." : "It takes: \(known.joined(separator: ", "))."))
        }
        for param in params {
            guard let value = args[param.name], !value.isNull else {
                if param.isRequired { throw .badRequest("\(param.name) is missing. \(param.note)") }
                continue
            }
            if let problem = param.problem(with: value) { throw .badRequest(problem + ".") }
        }
    }
}

/// Why something was not done, and what to do instead. An agent gets it as the result of
/// its call, marked as an error.
struct AgentRefusal: Error, Equatable, CustomStringConvertible {
    enum Code: String {
        case badRequest = "bad_request"
        case notFound = "not_found"
        /// Something else is being scanned, removed or changed.
        case busy
        /// The plan no longer says what is there, or is too old.
        case stalePlan = "stale_plan"
        case needsConfirm = "needs_confirm"
        /// The person pressed Stop.
        case stopped
        case tooMany = "too_many_requests"
        /// macOS, the disk or the network said no.
        case failed
        /// Not possible on this Mac or with this item.
        case unavailable
    }

    var code: Code
    var message: String
    var description: String { message }

    init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }

    static func badRequest(_ message: String) -> AgentRefusal { .init(.badRequest, message) }
    static func notFound(_ message: String) -> AgentRefusal { .init(.notFound, message) }

    var json: JSON { ["refused": .string(code.rawValue), "message": .string(message)] }
}

/// One call of a command: the arguments, who asks, and what it may use.
struct AgentCall {
    let service: AgentService
    let command: AgentCommand
    let client: String
    let args: [String: JSON]

    var app: AppModel { service.app }

    func text(_ name: String) -> String? { args[name]?.string }
    func number(_ name: String) -> Int? { args[name]?.int.map { Int(clamping: $0) } }
    func flag(_ name: String) -> Bool { args[name]?.bool ?? false }
    func texts(_ name: String) -> [String] { args[name]?.array?.compactMap(\.string) ?? [] }

    func required(_ name: String) throws(AgentRefusal) -> String {
        guard let value = text(name) else { throw .badRequest("\(name) is missing.") }
        return value
    }

    /// One page of a list, with a line on how to get the rest.
    func page<Item>(_ items: [Item], _ json: (Item) -> JSON) -> [String: JSON] {
        let limit = min(max(number("limit") ?? 20, 1), 50), offset = min(max(number("offset") ?? 0, 0), items.count)
        let shown = items.dropFirst(offset).prefix(limit)
        var out: [String: JSON] = ["rows": .array(shown.map(json)), "total": .count(items.count)]
        let next = offset + shown.count
        if next < items.count {
            out["more"] = "\(items.count - next) more. Call again with offset \(next), or narrow the list."
        }
        return out
    }

    /// Refuses while something else is being scanned, removed or changed.
    func requireIdle() throws(AgentRefusal) {
        if let job = service.jobs.running.first(where: \.isExclusive) {
            throw .init(.busy, "Sauber is busy: \(job.title), for \(job.client) (job \(job.id)). One thing runs at a time. Wait for it with sauber_wait.")
        }
        if let what = service.whatIsRunning {
            throw .init(.busy, "Sauber is busy: \(what). One thing runs at a time. Try again when it is done; sauber_watch says when.")
        }
    }

    /// Starts work that takes a while and answers with a job. Work that is done in a moment
    /// is waited for, so its result comes at once.
    /// - shown: the title in the person's language, for the window. The title itself is for agents.
    func job(
        _ title: String, shown: String, exclusive: Bool = true, stop: (@MainActor () -> Void)? = nil,
        _ work: @escaping @MainActor () async throws -> JSON
    ) async throws(AgentRefusal) -> JSON {
        try service.requireNotStopped()
        if exclusive { try requireIdle() }
        let job = service.jobs.start(
            title, shown: shown, command: command.name, client: client, exclusive: exclusive, hint: command.shows(self), stop: stop, work)
        await service.jobs.wait(for: job, upTo: .milliseconds(1200))
        return job.json
    }
}

/// Where in the window something can be seen, for the "show" hint of a result.
struct AgentPlaceHint: Equatable {
    var screen: String
    var params: [String: String] = [:]
    /// The identifier of the control to point at, if there is one.
    var target: String?

    init(_ screen: AgentScreen, _ params: [String: String] = [:], target: String? = nil) {
        self.screen = screen.name
        self.params = params
        self.target = target
    }

    var link: String { AgentRoute(screen: screen, params: params).link }

    /// The hint as a result carries it: where to look while the work runs, or for what came
    /// of it. A link works when there is no window to show it in.
    func json(state: AgentJob.State = .done, title: String? = nil) -> JSON {
        var place: [String: JSON] = ["screen": .string(screen)]
        if !params.isEmpty { place["params"] = .object(params.mapValues { .string($0) }) }
        let words: (key: String, shape: String, color: String, text: String?) = switch state {
        case .running: ("while", "pointer", "blue", title)
        case .done: ("result", "outline", "green", L("Done"))
        case .stopped: ("result", "outline", "amber", L("Stopped"))
        case .failed: ("result", "outline", "red", L("This did not work"))
        }
        place["mark"] = .fields([
            "shape": .string(words.shape), "color": .string(words.color),
            "target": .fields(["id": .string(target ?? "heading:screen")]), "text": .text(words.text),
        ])
        return [words.key: .object(place), "link": .string(link)]
    }
}
