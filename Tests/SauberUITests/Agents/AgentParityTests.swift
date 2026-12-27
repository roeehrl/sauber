import Foundation
import Testing
@testable import SauberCore
@testable import SauberUI

/// An agent can do what a person can do: everything a model offers the windows is behind a
/// command, or on the list below with its reason.
@MainActor struct AgentParityTests {
    /// What no command stands for, and why. By name for all models, or for one model.
    static let exceptions: [String: String] = [
        // Ticks and views of the window. Commands name what they mean instead.
        "toggle": "a tick in the window; commands take ids", "setAllSelected": "ticks in the window; commands take ids",
        "isSelected": "reads a tick", "selection": "reads a tick", "checkState": "reads a tick", "state": "reads a tick",
        "canToggle": "reads a tick", "selectedParts": "reads a tick", "selectedBytes": "reads a tick", "figures": "a figure on the screen",
        "focus": "the row in the side panel; sauber_gui_show has it", "swapFocused": "ticks in the window; duplicates.trash takes paths",
        "showAll": "unfolds a list; commands have pages", "frees": "a figure on the screen", "count": "a figure on the screen",
        "summaryText": "words on the screen", "panelTitle": "words on the screen", "panelNote": "words on the screen",
        "footerNote": "words on the screen", "icon": "a picture", "sidebarBadge": "a figure on the screen", "clearNotice": "closes a line on the screen",
        // Opens another app in front of the person.
        "reveal": "brings Finder to the front; agents get the path", "openSettings": "opens System Settings", "open": "opens System Settings, or follows a link: sauber_gui_show",
        "openLoginItemsSettings": "opens System Settings", "openReleasePage": "opens the browser; updates.status has the link",
        "copyInstallCommand": "writes on the clipboard; protection.findings has the command",
        "title": "words on the screen", "chooseHomeFolder": "an open panel only the person can answer",
        "openInLDManager": "opens another app; startup.list has the link", "getLDManager": "opens the browser",
        "hideLDManagerHint": "closes a line on the screen", "suggestsLDManager": "whether a line is on the screen",
        "lookForLDManager": "when Sauber comes to the front", "show": "where a list stands; sauber_gui_show has it",
        // Secrets stay with the person.
        "saveToken": "a secret", "saveVirusTotalKey": "a secret", "removeVirusTotalKey": "a secret", "refreshKeyState": "whether there is a secret",
        // The app's own housekeeping, with no button.
        "loadDemo": "sample data", "applySampleTicks": "sample data", "start": "at launch", "stop": "the clock of the menu bar figures",
        "appBecameActive": "when Sauber comes to the front", "becameActive": "when Sauber comes to the front", "syncSettings": "keeps two copies the same",
        "model": "finds a model",
        "stopCleaning": "the person's Stop button; an agent's clean ends with its own job",
        "reopenAsIs": "follows the switch the person turns on in System Settings; an agent cannot grant Full Disk Access",
        "DiskMapModel.show": "where the map stands; sauber_gui_show has it", "StatsModel.start": "the clock of the menu bar figures",
    ]

    private static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/SauberUI")

    private static func files(in folder: String) throws -> [(name: String, text: String)] {
        let root = sources.appendingPathComponent(folder)
        let all = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        return try all.filter { $0.pathExtension == "swift" }.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// "SystemJunkModel.scan" for every public function of the models.
    private static func offered() throws -> Set<String> {
        var found = Set<String>()
        for file in try files(in: "Screens") + files(in: "Model") {
            var type = ""
            for line in file.text.split(separator: "\n") {
                if let match = line.firstMatch(of: #/^(?:public |nonisolated )*(?:final )?(?:class|extension) (\w+)/#) { type = String(match.1) }
                guard ["Model", "Actions"].contains(where: type.hasSuffix),
                      let match = line.firstMatch(of: #/^    (?:@\w+ )*public (?:static )?func (\w+)/#) else { continue }
                found.insert("\(type).\(match.1)")
            }
        }
        return found
    }

    @Test func everyActionHasACommandOrAReason() throws {
        let offered = try Self.offered()
        #expect(offered.count > 80, "the models were not read")
        let covered = Set(AgentCommands.all.flatMap(\.covers))
        for action in offered.subtracting(covered).sorted() {
            let name = String(action.drop { $0 != "." }.dropFirst())
            #expect(Self.exceptions[action] ?? Self.exceptions[name] != nil, "\(action) has no command. Give it one, or a reason in the exceptions")
        }
    }

    @Test func aCommandStandsOnlyForWhatExists() throws {
        let everything = try (Self.files(in: "Screens") + Self.files(in: "Model")).map(\.text).joined()
        for command in AgentCommands.all {
            for action in command.covers {
                let parts = action.split(separator: ".")
                #expect(everything.contains("class \(parts[0])") && everything.contains("func \(parts[1])("), "\(command.name) names \(action)")
            }
        }
    }

    @Test func theCatalogueIsInOrder() {
        let names = AgentCommands.all.map(\.name)
        #expect(Set(names).count == names.count)
        for command in AgentCommands.all {
            #expect(command.name.wholeMatch(of: /[a-z]+\.[a-z_]+/) != nil, "\(command.name)")
            #expect(command.summary.hasSuffix("."), "\(command.name)")
            #expect(!command.params.contains { $0.name == "confirm" }, "\(command.name): confirm comes by itself")
            #expect((command.schema["required"]?.array ?? []).allSatisfy { command.schema["properties"]?[$0.string ?? ""] != nil })
        }
        // A plan is made by a command that reads and carried out by one that cannot be taken back.
        for command in AgentCommands.all where command.params.contains(where: { $0.name == "plan" }) {
            #expect(command.effect == .danger, "\(command.name)")
        }
    }

    @Test func toolsStandForCommandsThatExist() throws {
        #expect(AgentTool.all.count <= 16, "more tools than an agent can keep in mind")
        for tool in AgentTool.all {
            for name in tool.uses { #expect(AgentCommands.find(name) != nil, "\(tool.name) uses \(name)") }
            #expect(tool.name.hasPrefix("sauber_"))
        }
    }

    /// The whole of what a client loads at its start stays small.
    @Test func theIntroductionIsShort() {
        #expect(JSON.array(AgentService.catalogue.tools).data.count < 20_000)
        #expect(AgentService.catalogue.instructions.count < 4_000)
    }

    @Test func everyScreenCanBeReachedAndLinkedTo() async throws {
        let home = try AppHome()
        defer { home.remove() }
        let app = makeApp(home.context())
        for screen in AgentScreen.all {
            let route = AgentRoute(screen: screen.name)
            let link = try #require(URL(string: route.link))
            #expect(AgentRoute(link)?.screen.lowercased() == screen.name.lowercased(), "\(route.link)")
            try route.go(in: app)
            switch screen {
            case .section(let section): #expect(app.selection == section)
            case .settings(let tab): #expect(app.settingsTab == tab)
            }
        }
        #expect(AgentScreen.all.count == SectionID.allCases.count + SettingsTab.allCases.count)
    }

    /// The rows a setting is said to be on are there under that name.
    @Test func settingsNameRowsThatExist() throws {
        let panes = try (Self.files(in: "Screens/Settings") + Self.files(in: "Screens/Updates")).map(\.text).joined()
        for setting in AgentSetting.all {
            guard let row = setting.row else { continue }
            #expect(panes.contains("\"\(row)\""), "\(setting.name) is said to be at \"\(row)\"")
        }
    }

    /// Windows ask models. Work of their own would be out of an agent's reach.
    @Test func viewsRemoveNothingThemselves() throws {
        for file in try Self.files(in: "Screens") where !file.name.hasSuffix("Model.swift") {
            for work in ["removeItem(", "trashItem(", "engine.run(", "ProcessRunner.", "setAttributes("] {
                #expect(!file.text.contains(work), "\(file.name) has \(work)")
            }
        }
    }
}
