import AppKit
import SauberCore
import SwiftUI

// Where the parts of the app meet: what one screen offers another.

extension StartupModel: NewStartupItemsNaming {}

extension UpdateModel: WaitingUpdateDescribing {
    /// "Released 23 Dec, 18 MB"
    public var waitingUpdateDetail: String? {
        guard let release, isNewer else { return nil }
        let text = UpdateWording.released(release, units: context.settings.value.units).replacingOccurrences(of: " · ", with: ", ")
        return text.isEmpty ? nil : text
    }
}

public extension View {
    /// Lets the model open the app's windows. Applied to everything that can be the first
    /// thing on screen: the main window and the menu bar item.
    func opensWindows() -> some View { modifier(OpensWindows()) }
}

private struct OpensWindows: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            app.openSettings = { tab in
                app.settingsTab = tab
                openWindow(id: "settings")
                NSApp.activate()
            }
        }
    }
}
