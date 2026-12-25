import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Startup screen.

public struct StartupScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        ScreenScaffold(SectionID.startup.title) {
            SummaryLine(ByteFormat.string(app.startup.totals.foundBytes), app.startup.headline)
            Panel {
                Text("This section is being built.")
                    .foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FooterBar("")
        }
    }
}
