import SauberCore
import SwiftUI

/// Settings, Menu Bar: whether Sauber sits in the menu bar and what it shows there.
struct SettingsMenuBarPane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        @Bindable var settings = app.settings
        let shown = settings.value.showMenuBarItem
        let free = Fmt.size(app.volume.freeBytes, settings.value.units)
        VStack(spacing: 18) {
            SettingsGroup(
                title: L("Menu bar"),
                note: L("Scheduled scans and their notifications do not need the menu bar icon.")
            ) {
                SettingsRow(first: true, title: L("Show Sauber in the menu bar"), detail: L("The disk and what is safe to clear, one click away")) {
                    SBSwitch($settings.value.showMenuBarItem, label: L("Show Sauber in the menu bar"))
                }
                SettingsRow(title: L("Show free space beside the icon"), detail: L("The free space on \(app.volume.name), as a figure"), dimmed: !shown) {
                    SBSwitch($settings.value.menuBarShowsFreeSpace, label: L("Show free space beside the icon"))
                }
                SettingsRow(title: L("Live figures"), detail: L("Processor, memory and network, read while the popover is open"), dimmed: !shown) {
                    SBSwitch($settings.value.menuBarLiveFigures, label: L("Live figures"))
                }
            }
            SettingsGroup(title: L("Preview")) {
                SettingsRow(
                    first: true, title: L("In the menu bar"),
                    detail: shown ? L("Click the icon for the disk, a scan and what needs a look") : L("Sauber is not in the menu bar")
                ) {
                    if shown {
                        HStack(spacing: 6) {
                            MenuBarGlyph(size: 14)
                            if settings.value.menuBarShowsFreeSpace {
                                Text(free).font(.sb(12.5, .medium)).tabular().lineLimit(1)
                            }
                        }
                        .foregroundStyle(t.ink)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(t.glassOn, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .fixedSize()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(settings.value.menuBarShowsFreeSpace ? L("Sauber icon with \(free)") : L("Sauber icon"))
                    } else {
                        Pill(L("Hidden"))
                    }
                }
            }
        }
    }
}
