import Foundation
import SauberCore

/// A screen that can be shown: a section of the main window or a pane of Settings. The one
/// list for links, for agents, and for the test that every screen can be reached.
public enum AgentScreen: Hashable, Sendable {
    case section(SectionID)
    case settings(SettingsTab)

    static let all: [AgentScreen] = SectionID.allCases.map(Self.section) + SettingsTab.allCases.map(Self.settings)

    /// Places a person can get to that nobody can be taken to, with the reason.
    static let exceptions = [
        "onboarding": "The first-run questions are the person's to answer, and nothing moves while they are open",
        "menuBar": "The popover belongs to the menu bar and closes when it loses the focus. All it shows is in the overview",
    ]

    /// "systemJunk", "settings.general"
    var name: String {
        switch self {
        case .section(let section): section.rawValue
        case .settings(let tab): "settings.\(tab.rawValue)"
        }
    }

    /// Finds a screen by its name, whatever the case: the host of a link has none.
    init?(name: String) {
        guard let found = Self.all.first(where: { $0.name.lowercased() == name.lowercased() }) else { return nil }
        self = found
    }

    var title: String {
        switch self {
        case .section(let section): section.title
        case .settings(let tab): "Settings, \(tab.title)"
        }
    }

    /// What it is for, in one sentence.
    var what: String {
        switch self {
        case .section(.overview): "Free space, the scan, and what is safe to clear in every section"
        case .section(.systemJunk): "Logs, app caches, browser caches and what updaters left behind"
        case .section(.developer): "Build folders, package caches, simulators and containers"
        case .section(.largeFiles): "Files that are large or were not opened for a long time"
        case .section(.duplicates): "Sets of identical files and of similar photos"
        case .section(.applications): "Installed apps, leftovers of removed ones, and app updates"
        case .section(.startup): "What runs without being asked"
        case .section(.maintenance): "Maintenance tasks, the activity log, the weekly scan and the helper tool"
        case .section(.diskMap): "A map of what uses the space, folder by folder"
        case .section(.protection): "macOS protections, app signatures, the deep scan and browsing traces"
        case .settings(.general): "What removing does, how Sauber looks, login, access"
        case .settings(.scanning): "From when a file counts as large, old or a duplicate"
        case .settings(.developer): "What Developer selects by itself, and where projects are"
        case .settings(.schedule): "The weekly scan and the low space warning"
        case .settings(.menuBar): "What Sauber shows in the menu bar"
        case .settings(.exclusions): "The files and folders every scan leaves alone"
        case .settings(.updates): "New versions of Sauber"
        case .settings(.agents): "Which agents are connected, how to connect one, and how much they show"
        }
    }

    /// What can be said about where on the screen to go.
    var params: [AgentParam] {
        let row = AgentParam("row", .text, "The row to select and scroll to, by the id the commands give it.")
        let query = AgentParam("query", .text, "What to put in the search field.")
        switch self {
        case .section(.systemJunk):
            return [AgentParam("kind", .choice(SystemJunkKindID.allCases.map(\.rawValue)), "Which kind of junk."), row, query]
        case .section(.largeFiles):
            return [AgentParam("kind", .choice(FileKind.allCases.map(\.rawValue)), "Only files of this kind."), row, query]
        case .section(.duplicates):
            return [AgentParam("tab", .choice(["exact", "similar"]), "Identical files or similar photos."), row]
        case .section(.applications):
            return [
                AgentParam("tab", .choice(ApplicationsModel.Tab.allCases.map(\.rawValue)), "Which list."), row, query,
                AgentParam("bundle", .text, "The app with this bundle ID, or what a removed one left behind."),
            ]
        case .section(.startup): return [row, query, AgentParam("label", .text, "The job with this launchd label.")]
        case .section(.developer), .section(.maintenance), .section(.protection): return [row]
        case .section(.diskMap): return [AgentParam("path", .text, "A folder of the map to go to.")]
        case .section(.overview), .settings: return []
        }
    }
}

/// A screen and where on it, as an agent, a link or a reopened app asks for it. Going
/// somewhere shows something and never does anything.
struct AgentRoute: Equatable {
    static let scheme = "sauber"

    var screen: String
    var params: [String: String] = [:]

    init(screen: String, params: [String: String] = [:]) {
        self.screen = screen
        self.params = params
    }

    /// Reads "sauber://systemJunk?kind=logs". Nil when it is not one of Sauber's links, or
    /// names a screen or a parameter that does not exist.
    init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let screen = AgentScreen(name: parts.host ?? "")
        else { return nil }
        var params: [String: String] = [:]
        for item in parts.queryItems ?? [] { params[item.name] = item.value ?? "" }
        self.init(screen: screen.name, params: params)
        guard (try? checked()) != nil else { return nil }
    }

    var link: String {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = screen
        if !params.isEmpty {
            parts.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return parts.string ?? "\(Self.scheme)://overview"
    }

    /// The screen, once the name and the parameters are known to be right.
    func checked() throws(AgentRefusal) -> AgentScreen {
        guard let screen = AgentScreen(name: screen) else {
            throw .notFound("There is no screen \"\(self.screen)\". sauber_gui lists them.")
        }
        try AgentParam.check(params.mapValues { .string($0) }, against: screen.params)
        return screen
    }

    /// Takes the app there. Changes only what is on show.
    func go(in app: AppModel) throws(AgentRefusal) {
        switch try checked() {
        case .settings(let tab): app.settingsTab = tab
        case .section(let section):
            let row = params["row"], query = params["query"]
            app.selection = section
            switch section {
            case .systemJunk:
                if let kind = params["kind"].flatMap(SystemJunkKindID.init) {
                    app.systemJunk.select(kind)
                } else if let row, let item = app.systemJunk.report?.items.first(where: { $0.id == row }) {
                    app.systemJunk.select(item.kind)
                }
                if let query { app.systemJunk.query = query }
                if let row { app.systemJunk.inspectedID = row }
            case .largeFiles:
                if params["kind"] != nil || row != nil { app.largeFiles.kindFilter = params["kind"].flatMap(FileKind.init) }
                if query != nil || row != nil { app.largeFiles.query = query ?? "" }
                if let row { app.largeFiles.focusedID = row }
            case .duplicates:
                let model = app.duplicates
                if let tab = params["tab"] { model.tab = tab == "similar" ? .similar : .exact }
                if let row {
                    if let set = model.exactSets.first(where: { $0.id == row }) {
                        model.tab = .exact
                        model.focus(set)
                    } else if let set = model.similarSets.first(where: { $0.id == row }) {
                        model.tab = .similar
                        model.focus(set)
                    }
                }
            case .applications:
                let model = app.applications
                if let tab = params["tab"].flatMap(ApplicationsModel.Tab.init) { model.tab = tab }
                if let row {
                    if params["tab"] == nil { model.tab = model.leftovers.contains { $0.id == row } ? .leftovers : .all }
                    switch model.tab {
                    case .all, .unused: model.focusedApp = row
                    case .leftovers: model.focusedLeftover = row
                    case .updates: model.focusedUpdate = row
                    }
                }
                if query != nil || row != nil { model.search = query ?? "" }
                if let bundle = params["bundle"], row == nil { model.show(bundle: bundle) }
            case .startup:
                if query != nil || row != nil { app.startup.query = query ?? "" }
                if let row { app.startup.selectedID = row } else if let label = params["label"] { app.startup.show(label: label) }
            case .diskMap:
                if let path = params["path"] { app.diskMap.show(path: path) }
            case .overview, .developer, .maintenance, .protection: break
            }
        }
    }

    /// Where the app is now, on one of its windows.
    static func now(in app: AppModel, settings: Bool) -> AgentRoute {
        guard !settings else { return AgentRoute(screen: AgentScreen.settings(app.settingsTab).name) }
        var params: [String: String] = [:]
        func note(_ name: String, _ value: String?) { if let value, !value.isEmpty { params[name] = value } }
        switch app.selection {
        case .systemJunk:
            note("kind", app.systemJunk.selectedKind.rawValue)
            note("row", app.systemJunk.inspected?.id)
            note("query", app.systemJunk.query)
        case .largeFiles:
            note("kind", app.largeFiles.kindFilter?.rawValue)
            note("row", app.largeFiles.focusedFile?.id)
            note("query", app.largeFiles.query)
        case .duplicates:
            note("tab", app.duplicates.tab == .exact ? "exact" : "similar")
            note("row", app.duplicates.focusedSet?.id)
        case .applications:
            note("tab", app.applications.tab.rawValue)
            note("row", app.applications.tab == .leftovers ? app.applications.inspectedLeftover?.id : app.applications.inspectedApp?.id)
            note("query", app.applications.search)
        case .startup:
            note("row", app.startup.selectedItem?.id)
            note("query", app.startup.query)
        case .diskMap: note("path", app.diskMap.current?.path)
        case .overview, .developer, .maintenance, .protection: break
        }
        return AgentRoute(screen: app.selection.rawValue, params: params)
    }
}
