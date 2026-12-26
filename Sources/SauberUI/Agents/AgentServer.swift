import Foundation
import SauberCore

/// The conversation with one client: letting it in, then the Model Context Protocol, one JSON
/// message per line. Several requests of a client may be answered at the same time.
extension AgentService {
    /// Answers may not be longer than this, so that one of them does not fill an agent's memory.
    static let longestAnswer = 20_000

    func serve(_ connection: AgentConnection) async {
        do {
            try connection.checkPeer(requirement: requirement)
        } catch {
            connection.postAndClose(["message": "\(error)"])
            return
        }
        connection.start()
        // Somebody who says nothing does not keep the door open.
        let impatience = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { connection.close() }
        }
        var lines = connection.lines.makeAsyncIterator()
        let hello = await lines.next().flatMap(JSON.parse)
        impatience.cancel()
        guard let hello else {
            connection.close()
            return
        }
        if let refusal = refusal(of: hello) {
            connection.postAndClose(["message": .string(refusal)])
        } else {
            await converse(connection)
        }
    }

    /// Why a relay is not let in, or nil.
    private func refusal(of hello: JSON) -> String? {
        guard hello["sauber"]?.string == "hello", let shown = hello["secret"]?.string, AgentEndpoint.same(shown, currentSecret) else {
            return "Sauber did not recognise this connection. Start it with the sauber command inside Sauber.app."
        }
        guard hello["wire"]?.int == Int64(AgentEndpoint.wireVersion) else {
            return "This connection is from another version of Sauber. Update Sauber, then restart the connection in this client."
        }
        return nil
    }

    private func converse(_ connection: AgentConnection) async {
        connection.post(["sauber": "welcome"])
        let session = AgentSession(connection: connection)
        add(session)
        for await line in connection.lines { receive(line, from: session) }
        // It hung up. What it was waiting for has nobody left to hear it; its jobs go on.
        for request in session.requests.values { request.cancel() }
        remove(session)
    }

    /// One message. Requests are answered as they are done, not in turn, so a long wait does
    /// not keep the client from pressing on or from calling it off.
    func receive(_ line: Data, from session: AgentSession) {
        session.heard()
        guard let message = JSON.parse(line), let method = message["method"]?.string else {
            session.connection?.post(AgentHandshake.error(.null, .init(-32600, "This is not a request")))
            return
        }
        if let name = AgentHandshake.clientName(message) { session.name = AgentSession.title(name) }
        guard let id = message["id"], !id.isNull else {
            if method == "notifications/cancelled", let called = message["params"]?["requestId"] {
                session.requests.removeValue(forKey: called.text)?.cancel()
            }
            return
        }
        let key = id.text
        session.requests[key] = Task { [weak self, weak session] in
            guard let self, let session else { return }
            let answer = await self.answer(message, id: id, from: session)
            // Called off meanwhile: then nothing more is said about it.
            guard !Task.isCancelled else { return }
            session.requests[key] = nil
            session.connection?.post(answer)
        }
    }

    func answer(_ message: JSON, id: JSON, from session: AgentSession) async -> JSON {
        if let answer = AgentHandshake(catalogue: Self.catalogue).answer(message) { return answer }
        do throws(AgentHandshake.Fault) {
            let isCurrent = try AgentHandshake.isCurrent(message)
            guard message["method"]?.string == "tools/call" else {
                throw .init(-32601, "There is no method \(message["method"]?.string ?? "")")
            }
            guard let name = message["params"]?["name"]?.string, let tool = AgentTool.find(name) else {
                throw .init(-32602, "There is no such tool. tools/list has them.")
            }
            let args = message["params"]?["arguments"]
            guard args == nil || args?.isNull == true || args?.object != nil else { throw .init(-32602, "arguments must be an object") }
            return AgentHandshake.result(id, await call(tool, args?.object ?? [:], for: session), isCurrent: isCurrent)
        } catch {
            return AgentHandshake.error(id, error)
        }
    }

    /// Runs a tool and puts what comes of it in a result. A refusal is a result too, marked
    /// as an error, so that the agent reads why.
    func call(_ tool: AgentTool, _ args: [String: JSON], for session: AgentSession) async -> JSON {
        var answer: JSON, isError = false
        do throws(AgentRefusal) {
            let fits = AgentTool.gui.contains(tool.name) ? session.intents.take() : session.calls.take()
            guard fits else { throw .init(.tooMany, "Too many calls in a minute. Slow down, and use sauber_wait or sauber_watch instead of asking again and again.") }
            try AgentParam.check(args, against: tool.params)
            if tool.uses.isEmpty { session.did(nil) }
            answer = try await tool.run(self, session, args)
        } catch {
            answer = error.json
            isError = true
        }
        answer = Self.shortened(answer.withoutNulls).adding(["showing": .string(app.settings.value.agentShowing.rawValue)])
        return ["content": [["type": "text", "text": .string(answer.text)]], "structuredContent": answer, "isError": .bool(isError)]
    }

    /// Halves the longest list until the answer is short enough, and says so.
    static func shortened(_ answer: JSON) -> JSON {
        var fields = answer.object ?? ["value": answer]
        var cut: Set<String> = []
        while JSON.object(fields).data.count > longestAnswer {
            guard let (name, rows) = fields.compactMap({ name, value in value.array.map { (name, $0) } })
                .filter({ $0.1.count > 1 }).max(by: { JSON.array($0.1).data.count < JSON.array($1.1).data.count })
            else { break }
            fields[name] = .array(Array(rows.prefix(rows.count / 2)))
            cut.insert(name)
        }
        if !cut.isEmpty {
            fields["shortened"] = .string("\(cut.sorted().joined(separator: ", ")) was cut to keep this answer short. Ask for fewer rows, use offset for the rest, or narrow it.")
        }
        return .object(fields)
    }
}
