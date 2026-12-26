import SauberCore
import SwiftUI

/// Settings, Exclusions: the paths every scan leaves alone.
struct SettingsExclusionsPane: View {
    @Environment(AppModel.self) private var app
    /// What the last "Add" left out, and why.
    @State private var problem = ""

    /// Paths the demo adds, one per press, in place of a picker.
    private static let demoPaths = [
        "~/Movies/Family Videos", "~/Documents/Archive", "~/Pictures", "~/Music",
    ]

    var body: some View {
        let paths = app.settings.value.exclusions
        VStack(spacing: 18) {
            if app.settingsActions.exclusionsAreLost {
                SettingsProblemLine(
                    text: L("The settings file was damaged, so paths you had excluded may be missing from this list. The old file is kept beside it as settings.json.broken. Scheduled cleaning is off until the list is right."),
                    actionTitle: L("The List Is Right")
                ) {
                    app.settingsActions.confirmExclusions()
                }
            }
            SettingsGroup(
                title: L("Skipped by every scan"),
                trailing: paths.isEmpty ? "" : L("\(paths.count) paths"),
                note: L("A scan does not look inside an excluded folder, so nothing in it is listed, measured or cleaned. Excluding a path removes nothing, and taking it off the list brings it back at the next scan."),
                problem: problem
            ) {
                SettingsPathRows(
                    paths: paths, empty: L("Nothing is excluded. A scan looks at everything it can read."),
                    addTitle: L("Add Folder or File\u{2026}"), visibleRows: 8, onAdd: add,
                    onRemove: { path in
                        app.settingsActions.removeExclusion(path)
                        problem = ""
                    })
            }
        }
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
                message: L("Choose what every scan should skip."), prompt: L("Exclude"), files: true)
            guard !picked.isEmpty else { return }
            problem = app.settingsActions.exclude(picked).joined(separator: Localization.gap)
        }
    }
}
