import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Maintenance screen.

public struct MaintenanceScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        ScreenScaffold(SectionID.maintenance.title) {
            SummaryLine(ByteFormat.string(app.maintenance.totals.foundBytes), app.maintenance.headline)
            Panel {
                Text("This section is being built.")
                    .foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FooterBar("")
        }
    }
}
