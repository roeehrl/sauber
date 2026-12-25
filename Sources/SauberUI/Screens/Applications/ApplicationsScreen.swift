import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Applications screen.

public struct ApplicationsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        ScreenScaffold(SectionID.applications.title) {
            SummaryLine(ByteFormat.string(app.applications.totals.foundBytes), app.applications.headline)
            Panel {
                Text("This section is being built.")
                    .foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FooterBar("")
        }
    }
}
