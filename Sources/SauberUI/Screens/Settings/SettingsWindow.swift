import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Settings window.

/// The Settings window: a row of tabs and the pane of the selected one.
public struct SettingsWindow: View {
    @Environment(AppModel.self) private var app

    public static let size = CGSize(width: 780, height: 664)

    public init() {}

    public var body: some View {
        Themed(appearance: app.settings.value.appearance) {
            SettingsBody()
        }
    }
}

private struct SettingsBody: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        VStack(spacing: 0) {
            Text(app.settingsTab.title).font(.sb(15, .semibold)).frame(height: 92)
            if app.settingsTab == .updates {
                UpdatesPane().frame(width: 580)
            }
            Spacer(minLength: 0)
        }
        .frame(width: SettingsWindow.size.width, height: SettingsWindow.size.height)
        .background(t.bg)
    }
}
