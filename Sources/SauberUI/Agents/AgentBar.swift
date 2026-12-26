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

    private var whoIsHere: String {
        let agents = app.agents
        if agents.isStopped { return L("Agents are stopped") }
        let names = agents.activeSessions.map(\.name) + agents.jobs.running.map(\.client)
        var seen = Set<String>()
        let each = names.filter { seen.insert($0).inserted }
        return each.isEmpty ? L("An agent is using Sauber") : L("\(each.formatted(.list(type: .and))) is using Sauber")
    }

    private var doing: String {
        let agents = app.agents
        if agents.isStopped { return isCompact ? L("They can only read") : L("Agents can read, but start, change and show nothing") }
        if let job = agents.jobs.running.last { return [job.shown, agents.activity(forPerson: true)].compactMap(\.self).joined(separator: ". ") }
        if let command = agents.activeSessions.last?.lastCommand { return AgentWords.done(command) }
        return L("Shows something in this window")
    }

    var body: some View {
        let agents = app.agents
        HStack(spacing: 10) {
            IconTile(.terminal, size: 26, tone: agents.isStopped ? .amber : .accent)
            VStack(alignment: .leading, spacing: 0) {
                Text(whoIsHere).font(.sb(12.5, .semibold))
                Text(doing).font(.sb(11.5)).foregroundStyle(t.ink3)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if agents.window.hasMarks, !isCompact {
                SBButton(L("Clear Marks"), size: .small) { agents.window.clearMarks() }
            }
            if !isCompact, !agents.isStopped { more }
            if agents.isStopped {
                SBButton(L("Resume"), size: .small, icon: .play) { agents.resume() }
            } else {
                SBButton(L("Stop"), kind: .danger, size: .small, icon: .stop) { agents.stop() }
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
        case .off: L("Nothing")
        case .result: L("Only results")
        case .checkpoints: L("Starts and results")
        case .steps: L("Every step")
        }
    }

    /// "Looked at large files": from the command's name.
    static func done(_ command: String) -> String {
        let group = command.prefix { $0 != "." }
        let isRead = AgentCommands.find(command)?.effect == .read
        // Whole sentences: what is looked at takes another form in many languages than what
        // is worked on.
        return switch group {
        case "scan": isRead ? L("Looked at the scan") : L("Worked on the scan")
        case "findings": isRead ? L("Looked at the findings") : L("Worked on the findings")
        case "clean": isRead ? L("Looked at what a clean would remove") : L("Worked on a clean")
        case "files": isRead ? L("Looked at large files") : L("Worked on large files")
        case "duplicates": isRead ? L("Looked at duplicates") : L("Worked on duplicates")
        case "trash": isRead ? L("Looked at the Trash") : L("Worked on the Trash")
        case "apps": isRead ? L("Looked at apps") : L("Worked on apps")
        case "startup": isRead ? L("Looked at startup items") : L("Worked on startup items")
        case "maintenance": isRead ? L("Looked at maintenance") : L("Worked on maintenance")
        case "disk": isRead ? L("Looked at the disk map") : L("Worked on the disk map")
        case "protection": isRead ? L("Looked at protection") : L("Worked on protection")
        case "settings", "schedule", "exclusions": isRead ? L("Looked at the settings") : L("Worked on the settings")
        case "updates": isRead ? L("Looked at new versions") : L("Worked on new versions")
        case "helper": isRead ? L("Looked at the helper tool") : L("Worked on the helper tool")
        case "log": isRead ? L("Looked at the activity log") : L("Worked on the activity log")
        default: L("Looked around")
        }
    }
}
