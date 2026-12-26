import AppKit
import SauberCore
import SwiftUI

/// Settings, Agents: who may use Sauber from outside, which clients are connected, and how
/// much of their work shows in the window.
struct SettingsAgentsPane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    @State private var model: AgentSetupModel?

    var body: some View {
        @Bindable var settings = app.settings
        let agents = app.agents
        let isOn = settings.value.agentsEnabled && !agents.isForbidden
        VStack(spacing: 18) {
            SettingsGroup(
                title: L("Agents"),
                note: L("A connected agent can do everything you can do in Sauber, removing things included, and is not asked again. So can any program that runs as you and starts the sauber command."),
                problem: agents.problem ?? ""
            ) {
                SettingsRow(
                    first: true, title: L("Let agents use Sauber"),
                    detail: agents.isForbidden ? L("Turned off by the organisation that manages this Mac") : L("Claude Code, Codex and other programs that speak MCP")
                ) {
                    SBSwitch(Binding(get: { isOn }, set: { agents.setEnabled($0) }), label: L("Let agents use Sauber"))
                        .disabled(agents.isForbidden)
                        .opacity(agents.isForbidden ? 0.45 : 1)
                }
                SettingsRow(title: L("Show the work"), detail: L("What an agent brings up in Sauber's window while it works"), dimmed: !isOn) {
                    SBMenuButton(
                        SauberSettings.AgentShowing.allCases.map { (id: $0, title: AgentWords.title($0)) },
                        selection: $settings.value.agentShowing, label: L("Show the work"))
                }
            }
            SettingsGroup(title: L("Connect"), problem: model?.problem ?? "") {
                ForEach(Array(AgentClient.allCases.enumerated()), id: \.element) { index, client in
                    clientRow(client, first: index == 0)
                }
                SettingsRow(title: L("Another client"), detail: L("Copies the lines most of them take in their list of servers")) {
                    SBButton(model?.hasCopied == true ? L("Copied") : L("Copy"), size: .small) { model?.copySnippet() }
                }
            }
            if isOn, !agents.sessions.isEmpty {
                SettingsGroup(title: L("Connected now")) {
                    ForEach(Array(agents.sessions.enumerated()), id: \.element.id) { index, session in
                        SettingsRow(first: index == 0, title: session.name, detail: said(session)) {
                            SBButton(L("Disconnect"), size: .small) { agents.disconnect(session) }
                        }
                    }
                }
            }
        }
        .task {
            if model == nil { model = AgentSetupModel(context: app.context) }
            await model?.refresh()
        }
    }

    private func said(_ session: AgentSession) -> String {
        "\(session.lastCommand.map(AgentWords.done) ?? L("Has not done anything yet")), \(Fmt.ago(session.lastSeen))"
    }

    private func clientRow(_ client: AgentClient, first: Bool) -> some View {
        let state = model?.states[client] ?? .missing
        let detail = switch state {
        case .missing: L("Not found on this Mac")
        case .notConnected: L("Not connected")
        case .connected: L("Connected. Takes effect the next time it starts")
        case .elsewhere: L("Connected to a Sauber in another place")
        }
        return SettingsRow(first: first, title: client.title, detail: detail, dimmed: state == .missing) {
            if model?.busy == client {
                Spinner(size: 16)
            } else if state == .connected {
                SBButton(L("Remove"), size: .small) { Task { await model?.disconnect(client) } }
            } else {
                SBButton(L("Connect"), size: .small) {
                    Task {
                        // Asking for a client to be connected is asking for agents.
                        if await model?.connect(client) == true { app.agents.setEnabled(true) }
                    }
                }
            }
        }
    }
}

/// What the Agents pane does to clients.
@Observable
final class AgentSetupModel {
    private let context: AppContext
    private(set) var states: [AgentClient: AgentClients.State] = [:]
    private(set) var busy: AgentClient?
    private(set) var problem = ""
    private(set) var hasCopied = false

    init(context: AppContext) {
        self.context = context
    }

    private var clients: AgentClients { AgentClients(env: context.env) }

    func refresh() async {
        if context.isDemo {
            states = [.claudeCode: context.settings.value.agentsEnabled ? .connected : .notConnected, .claudeDesktop: .notConnected, .codex: .notConnected, .cursor: .missing]
            return
        }
        let clients = clients
        states = await Task.detached {
            Dictionary(uniqueKeysWithValues: AgentClient.allCases.map { ($0, clients.state(of: $0)) })
        }.value
    }

    /// Whether the client is connected now.
    @discardableResult
    func connect(_ client: AgentClient) async -> Bool {
        await change(client) { try await $0.connect(client) }
        return problem.isEmpty && states[client] == .connected
    }
    func disconnect(_ client: AgentClient) async { await change(client) { try await $0.disconnect(client) } }

    private func change(_ client: AgentClient, _ work: @Sendable (AgentClients) async throws -> Void) async {
        guard busy == nil, !context.isDemo else { return }
        busy = client
        problem = ""
        do {
            try await work(clients)
        } catch {
            problem = L("\(client.title) was not changed.") + " \(error)"
        }
        await refresh()
        busy = nil
    }

    func copySnippet() {
        guard !context.isDemo else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(clients.snippet, forType: .string)
        hasCopied = true
    }
}
