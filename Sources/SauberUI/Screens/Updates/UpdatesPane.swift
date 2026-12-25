import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Updates pane of Settings.

/// Settings, Updates: the installed version, a waiting release and its checks.
public struct UpdatesPane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        Panel(padding: 14) {
            Text("Sauber \(AppInfo.version)").font(.sb(15, .semibold)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
