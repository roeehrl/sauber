import SauberCore
import SwiftUI

/// Settings, Scanning: what counts as large, as old and as a duplicate worth listing.
struct SettingsScanningPane: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        let units = settings.value.units
        VStack(spacing: 18) {
            SettingsGroup(
                title: L("Large & Old Files"),
                note: L("A file is listed when it is both this large and unopened this long. Nothing there is selected for you.")
            ) {
                SettingsRow(first: true, title: L("List files over"), detail: L("The smallest file worth a look")) {
                    SBMenuButton(
                        SettingsChoices.sizeOptions(
                            [(100, .megabytes), (250, .megabytes), (500, .megabytes), (1, .gigabytes), (2, .gigabytes), (5, .gigabytes)],
                            current: settings.value.largeFileMinimumBytes, units: units),
                        selection: $settings.value.largeFileMinimumBytes, label: L("List files over"))
                }
                SettingsRow(title: L("Unopened for at least"), detail: L("Counted from the last day the file was opened")) {
                    SBMenuButton(
                        SettingsChoices.dayOptions([90, 180, 365, 730], current: settings.value.oldFileMinimumDays, title: SettingsChoices.age),
                        selection: $settings.value.oldFileMinimumDays, label: L("Unopened for at least"))
                }
            }
            SettingsGroup(
                title: L("Duplicates"),
                note: L("One copy of every file always stays. The extra copies go to the Trash.")
            ) {
                SettingsRow(first: true, title: L("Smallest duplicate worth listing"), detail: L("Smaller copies free too little to be worth a look")) {
                    SBMenuButton(
                        SettingsChoices.sizeOptions(
                            [(100, .kilobytes), (1, .megabytes), (10, .megabytes), (100, .megabytes)],
                            current: settings.value.duplicateMinimumBytes, units: units),
                        selection: $settings.value.duplicateMinimumBytes, label: L("Smallest duplicate worth listing"))
                }
                SettingsRow(title: L("Copy to keep"), detail: L("The other copies are the ones selected for the Trash")) {
                    SBSegmented(
                        [SBSegment(SauberSettings.KeepDuplicate.oldest, L("Oldest")), SBSegment(.newest, L("Newest"))],
                        selection: $settings.value.keepDuplicate, label: L("Copy to keep"))
                }
            }
            SettingsFootnote(text: L("Changes apply from the next scan."))
        }
    }
}

/// One quiet line at the foot of a pane.
struct SettingsFootnote: View {
    @Environment(\.theme) private var t
    let text: String

    var body: some View {
        Text(text).font(.sb(12)).foregroundStyle(t.ink3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }
}
