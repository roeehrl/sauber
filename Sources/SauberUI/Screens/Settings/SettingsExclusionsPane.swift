import SauberCore
import SwiftUI

/// Settings, Exclusions: the paths every scan leaves alone.
struct SettingsExclusionsPane: View {
    @Environment(AppModel.self) private var app
    /// What the last "Add" left out, and why.
    @State private var problem = ""
    /// The stored list could not be read, and the user has not said yet that this one is right.
    @State private var isLost = false

    /// Paths the demo adds, one per press, in place of a picker.
    private static let demoPaths = [
        "~/Projects/atlas", "~/Movies/Old recordings", "~/Documents/Archive", "~/.colima", "~/Pictures",
    ]

    var body: some View {
        let paths = app.settings.value.exclusions
        VStack(spacing: 18) {
            if isLost {
                SettingsProblemLine(
                    text: "The settings file was damaged, so paths you had excluded may be missing from this list. The old file is kept beside it as settings.json.broken. Scheduled cleaning is off until the list is right.",
                    actionTitle: "The List Is Right"
                ) {
                    app.context.settings.confirmExclusions()
                    isLost = false
                }
            }
            SettingsGroup(
                title: "Skipped by every scan",
                trailing: paths.isEmpty ? "" : Fmt.count(paths.count, "path"),
                note: "A scan does not look inside an excluded folder, so nothing in it is listed, measured or cleaned. Excluding a path removes nothing, and taking it off the list brings it back at the next scan.",
                problem: problem
            ) {
                SettingsPathRows(
                    paths: paths, empty: "Nothing is excluded. A scan looks at everything it can read.",
                    addTitle: "Add Folder or File\u{2026}", visibleRows: 8, onAdd: add,
                    onRemove: { path in
                        app.settings.value.exclusions = SettingsPaths.removing(path, from: app.settings.value.exclusions)
                        problem = ""
                    })
            }
        }
        .onAppear { isLost = app.context.settings.lostExclusions }
    }

    private func add() {
        if app.context.isDemo {
            let listed = app.settings.value.exclusions
            if let next = Self.demoPaths.first(where: { !listed.contains($0) }) {
                app.settings.value.exclusions.append(next)
            }
            return
        }
        Task {
            let picked = await SettingsPicker.pick(
                message: "Choose what every scan should skip.", prompt: "Exclude", files: true)
            guard !picked.isEmpty else { return }
            let change = SettingsPaths.adding(
                picked, to: app.settings.value.exclusions, purpose: .exclusions, env: app.context.env)
            app.settings.value.exclusions = change.paths
            problem = change.notes.joined(separator: " ")
        }
    }
}
