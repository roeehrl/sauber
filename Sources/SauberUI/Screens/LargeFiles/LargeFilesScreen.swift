import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real LargeFiles screen.

public struct LargeFilesScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        ScreenScaffold(SectionID.largeFiles.title) {
            SummaryLine(ByteFormat.string(app.largeFiles.totals.foundBytes), app.largeFiles.headline)
            Panel {
                Text("This section is being built.")
                    .foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FooterBar("")
        }
    }
}
