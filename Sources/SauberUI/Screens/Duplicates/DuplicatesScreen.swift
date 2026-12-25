import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Duplicates screen.

public struct DuplicatesScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        ScreenScaffold(SectionID.duplicates.title) {
            SummaryLine(ByteFormat.string(app.duplicates.totals.foundBytes), app.duplicates.headline)
            Panel {
                Text("This section is being built.")
                    .foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FooterBar("")
        }
    }
}
