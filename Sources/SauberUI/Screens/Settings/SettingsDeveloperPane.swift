import SauberCore
import SwiftUI

/// Settings, Developer: what counts as stale and where projects are looked for.
struct SettingsDeveloperPane: View {
    @Environment(AppModel.self) private var app
    /// What the last "Add Folder" left out, and why.
    @State private var problem = ""

    /// Folders the demo adds, one per press, in place of a folder picker.
    private static let demoFolders = ["~/Projects", "~/Work", "~/Code", "~/Documents/Experiments"]

    var body: some View {
        @Bindable var settings = app.settings
        let folders = settings.value.projectFolders
        VStack(spacing: 18) {
            SettingsGroup(title: "What Developer selects") {
                SettingsRow(first: true, title: "What to select", detail: "Stale only leaves alone what you built or ran lately") {
                    SBSegmented(
                        [SBSegment(SauberSettings.DeveloperScope.staleOnly, "Stale only"), SBSegment(.everything, "Everything")],
                        selection: $settings.value.developerScope, label: "What to select")
                }
                SettingsRow(title: "A build folder is stale when untouched for", detail: "node_modules, target, build, dist and .venv folders") {
                    SBMenuButton(
                        SettingsChoices.dayOptions([7, 14, 30, 60, 90], current: settings.value.staleBuildFolderDays, title: SettingsChoices.days),
                        selection: $settings.value.staleBuildFolderDays, label: "A build folder is stale when untouched for")
                }
                SettingsRow(title: "A simulator is stale when not booted for", detail: "Xcode's simulator devices and their data") {
                    SBMenuButton(
                        SettingsChoices.dayOptions([30, 60, 90, 180], current: settings.value.staleSimulatorDays, title: SettingsChoices.days),
                        selection: $settings.value.staleSimulatorDays, label: "A simulator is stale when not booted for")
                }
            }
            SettingsGroup(
                title: "Project folders",
                trailing: folders.isEmpty ? "Whole home folder" : Fmt.count(folders.count, "folder"),
                // What the last "Add Folder" said takes the place of the explanation, so
                // the pane keeps fitting the window.
                note: problem.isEmpty
                    ? "Build folders are looked for inside these folders. With none listed, Sauber searches your whole home folder."
                    : "",
                problem: problem
            ) {
                SettingsPathRows(
                    paths: folders, empty: "No folders listed. The whole home folder is searched.",
                    addTitle: "Add Folder\u{2026}", onAdd: add,
                    onRemove: { path in
                        app.settings.value.projectFolders = SettingsPaths.removing(path, from: app.settings.value.projectFolders)
                        problem = ""
                    })
            }
        }
        // The Overview's figure follows at once, without a new scan.
        .onChange(of: settings.value.developerScope) { _, scope in app.developer.applyScope(scope) }
    }

    private func add() {
        if app.context.isDemo {
            let listed = app.settings.value.projectFolders
            if let next = Self.demoFolders.first(where: { !listed.contains($0) }) {
                app.settings.value.projectFolders.append(next)
            }
            return
        }
        Task {
            let picked = await SettingsPicker.pick(
                message: "Choose the folders that hold your projects.", prompt: "Add", files: false)
            guard !picked.isEmpty else { return }
            let change = SettingsPaths.adding(
                picked, to: app.settings.value.projectFolders, purpose: .projectFolders, env: app.context.env)
            app.settings.value.projectFolders = change.paths
            problem = change.notes.joined(separator: " ")
        }
    }
}
