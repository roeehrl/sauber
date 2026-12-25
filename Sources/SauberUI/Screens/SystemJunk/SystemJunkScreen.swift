import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real SystemJunk screen.

public struct SystemJunkScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        ScreenScaffold(SectionID.systemJunk.title) {
            SummaryLine(ByteFormat.string(app.systemJunk.totals.foundBytes), app.systemJunk.headline)
            Panel {
                Text("This section is being built.")
                    .foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FooterBar("")
        }
    }
}
