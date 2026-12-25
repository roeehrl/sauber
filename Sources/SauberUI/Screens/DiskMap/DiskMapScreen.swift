import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real DiskMap screen.

public struct DiskMapScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        ScreenScaffold(SectionID.diskMap.title) {
            SummaryLine(ByteFormat.string(app.diskMap.totals.foundBytes), app.diskMap.headline)
            Panel {
                Text("This section is being built.")
                    .foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FooterBar("")
        }
    }
}
