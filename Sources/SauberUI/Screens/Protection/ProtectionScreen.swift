import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real Protection screen.

public struct ProtectionScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        ScreenScaffold(SectionID.protection.title) {
            SummaryLine(ByteFormat.string(app.protection.totals.foundBytes), app.protection.headline)
            Panel {
                Text("This section is being built.")
                    .foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FooterBar("")
        }
    }
}
