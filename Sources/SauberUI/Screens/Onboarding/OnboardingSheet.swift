import SauberCore
import SwiftUI

// PLACEHOLDER: replaced by the real first-run sheet.

/// The first-run sheet that explains Full Disk Access. Drawn over the main window.
public struct OnboardingSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        ZStack {
            Color.black.opacity(0.5)
            Panel(padding: 28) {
                VStack(spacing: 16) {
                    Text("Let Sauber see the whole disk").font(.sb(20, .semibold))
                    SBButton("Scan Without It", size: .large) { app.showsOnboarding = false }
                }
            }
            .frame(width: 540)
        }
    }
}
