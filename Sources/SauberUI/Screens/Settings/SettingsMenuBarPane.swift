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
                title: "Menu bar",
                note: "Scheduled scans and their notifications do not need the menu bar icon."
            ) {
                SettingsRow(first: true, title: "Show Sauber in the menu bar", detail: "The disk and what is safe to clear, one click away") {
                    SBSwitch($settings.value.showMenuBarItem, label: "Show Sauber in the menu bar")
                }
                SettingsRow(title: "Show free space beside the icon", detail: "The free space on \(app.volume.name), as a figure", dimmed: !shown) {
                    SBSwitch($settings.value.menuBarShowsFreeSpace, label: "Show free space beside the icon")
                }
                SettingsRow(title: "Live figures", detail: "Processor, memory and network, read while the popover is open", dimmed: !shown) {
                    SBSwitch($settings.value.menuBarLiveFigures, label: "Live figures")
                }
            }
            SettingsGroup(title: "Preview") {
                SettingsRow(
                    first: true, title: "In the menu bar",
                    detail: shown ? "Click the icon for the disk, a scan and what needs a look" : "Sauber is not in the menu bar"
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
                        .accessibilityLabel(settings.value.menuBarShowsFreeSpace ? "Sauber icon with \(free)" : "Sauber icon")
                    } else {
                        Pill("Hidden")
                    }
                }
            }
        }
    }
}
