import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Developer screen.

public struct DeveloperScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        ScreenScaffold(SectionID.developer.title) {
            SummaryLine(ByteFormat.string(app.developer.totals.foundBytes), app.developer.headline)
            Panel {
                Text("This section is being built.")
                    .foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FooterBar("")
        }
    }
}
