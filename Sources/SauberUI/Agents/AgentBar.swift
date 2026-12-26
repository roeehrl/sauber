import SauberCore
import SwiftUI

/// Says which agent is at work and what it is doing, with the way to stop it. In the window's
/// own frame, so nothing an agent does covers it.
struct AgentBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    /// Less room: in the menu bar and in Settings.
    var isCompact = false

    /// Whether there is anything to say.
    static func isNeeded(_ agents: AgentService) -> Bool {
        agents.isStopped || !agents.activeSessions.isEmpty || agents.window.hasMarks || !agents.jobs.running.isEmpty
    }

    private var names: String {
        let names = app.agents.activeSessions.map(\.name) + app.agents.jobs.running.map(\.client)
        var seen = Set<String>()
        let each = names.filter { seen.insert($0).inserted }
        return each.isEmpty ? "An agent" : each.formatted(.list(type: .and))
    }

    private var doing: String {
        let agents = app.agents
        if agents.isStopped { return isCompact ? "They can only read" : "Agents can read, but start, change and show nothing" }
        if let job = agents.jobs.running.last { return [job.title, job.activity()].compactMap(\.self).joined(separator: ". ") }
        if let command = agents.activeSessions.last?.lastCommand { return AgentWords.done(command) }
        return "Shows something in this window"
    }

    var body: some View {
        let agents = app.agents
        HStack(spacing: 10) {
            IconTile(.terminal, size: 26, tone: agents.isStopped ? .amber : .accent)
            VStack(alignment: .leading, spacing: 0) {
                Text(agents.isStopped ? "Agents are stopped" : "\(names) is using Sauber").font(.sb(12.5, .semibold))
                Text(doing).font(.sb(11.5)).foregroundStyle(t.ink3)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if agents.window.hasMarks, !isCompact {
                SBButton("Clear Marks", size: .small) { agents.window.clearMarks() }
            }
            if !isCompact, !agents.isStopped { more }
            if agents.isStopped {
                SBButton("Resume", size: .small, icon: .play) { agents.resume() }
            } else {
                SBButton("Stop", kind: .danger, size: .small, icon: .stop) { agents.stop() }
                    .help("Ends what runs for agents, after the item it is on, and lets them change and show nothing until you press Resume. Escape twice does the same.")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .frame(height: 44)
        .background(t.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(agents.isStopped ? t.line2 : t.accentLine, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agents")
    }

    /// How much is shown, and the way out for one agent.
    private var more: some View {
        let agents = app.agents
        return Menu {
            Picker("Show the work", selection: Binding(
                get: { app.settings.value.agentShowing }, set: { app.settings.value.agentShowing = $0 }
            )) {
                ForEach(SauberSettings.AgentShowing.allCases, id: \.self) { Text(AgentWords.title($0)).tag($0) }
            }
            Divider()
            ForEach(agents.sessions) { session in
                Button("Disconnect \(session.name)") { agents.disconnect(session) }
            }
            Button("Agent Settings…") { app.openSettings(.agents) }
        } label: {
            SBIcon(.dots, size: 15).foregroundStyle(t.ink2).frame(width: 28, height: 26).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More about agents")
    }
}

/// The words for what agents do.
enum AgentWords {
    static func title(_ showing: SauberSettings.AgentShowing) -> String {
        switch showing {
        case .off: "Nothing"
        case .result: "Only results"
        case .checkpoints: "Starts and results"
        case .steps: "Every step"
        }
    }

    /// "Looked at large files": from the command's name.
    static func done(_ command: String) -> String {
        let group = command.prefix { $0 != "." }
        let isRead = AgentCommands.find(command)?.effect == .read
        let what = switch group {
        case "scan": "the scan"
        case "findings": "the findings"
        case "clean": isRead ? "what a clean would remove" : "a clean"
        case "files": "large files"
        case "duplicates": "duplicates"
        case "trash": "the Trash"
        case "apps": "apps"
        case "startup": "startup items"
        case "maintenance": "maintenance"
        case "disk": "the disk map"
        case "protection": "protection"
        case "settings", "schedule", "exclusions": "the settings"
        case "updates": "new versions"
        case "helper": "the helper tool"
        case "log": "the activity log"
        default: ""
        }
        guard !what.isEmpty else { return "Looked around" }
        return isRead ? "Looked at \(what)" : "Worked on \(what)"
    }
}
