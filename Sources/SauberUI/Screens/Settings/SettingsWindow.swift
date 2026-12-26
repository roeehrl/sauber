import AppKit
import SauberCore
import SwiftUI

/// The Settings window: a row of tabs and the pane of the selected one.
public struct SettingsWindow: View {
    @Environment(AppModel.self) private var app

    public static let size = CGSize(width: 780, height: 664)
    /// How wide every pane is. The panes are centred in the window.
    public static let paneWidth: CGFloat = 580

    public init() {}

    public var body: some View {
        Themed(appearance: app.settings.value.appearance) {
            SettingsBody()
        }
        .environment(\.byteUnits, app.settings.value.units)
    }
}

private struct SettingsBody: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                SettingsTabBar()
                    .frame(maxWidth: .infinity)
                    .frame(height: 92)
                    // The window has no title bar, so the strip around the tabs moves it.
                    .background(Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()))
                // Every pane fits the window. Only a long error line under a group can make one
                // taller; it then scrolls and nothing is cut off.
                ScrollView(.vertical) {
                    pane
                        .frame(width: SettingsWindow.paneWidth)
                        .padding(.top, 6)
                        .padding(.bottom, 16)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .modifier(MarkedByAgents(view: app.context.isDemo ? nil : app.agents.window.settings))
            // Outside of what agents can draw on.
            if AgentBar.isNeeded(app.agents) {
                AgentBar(isCompact: true).frame(width: SettingsWindow.paneWidth).padding(.vertical, 12)
            }
        }
        .frame(width: SettingsWindow.size.width, height: SettingsWindow.size.height, alignment: .top)
        .background(t.bg)
        .background(SettingsWindowGround(color: NSColor(t.bg)))
        .ignoresSafeArea()
    }

    @ViewBuilder private var pane: some View {
        switch app.settingsTab {
        case .general: SettingsGeneralPane()
        case .scanning: SettingsScanningPane()
        case .developer: SettingsDeveloperPane()
        case .schedule: SettingsSchedulePane()
        case .menuBar: SettingsMenuBarPane()
        case .exclusions: SettingsExclusionsPane()
        case .updates: UpdatesPane()
        case .agents: SettingsAgentsPane()
        }
    }
}

/// The tabs in one capsule, the selected one lit.
private struct SettingsTabBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        HStack(spacing: 2) {
            ForEach(app.visibleSettingsTabs) { tab in
                let on = app.settingsTab == tab
                Button {
                    app.settingsTab = tab
                } label: {
                    VStack(spacing: 4) {
                        SBIcon(tab.icon, size: 19).foregroundStyle(on ? t.accentText : t.ink3)
                        Text(tab.title).font(.sb(11.5, .medium)).foregroundStyle(on ? t.ink : t.ink2)
                            .lineLimit(1)
                    }
                    .frame(width: 78, height: 52)
                    .background(on ? t.glassOn : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(on ? .isSelected : [])
                .agentPlace(.tab, tab.title, value: on ? "selected" : nil)
            }
        }
        // Four points of room and one for the hairline, which is drawn inside the shape.
        .padding(5)
        .background(t.glass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(t.glassLine, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
    }
}

/// Gives the window itself the colour of the pane, so no other colour shows behind the
/// hidden title bar or while the window opens.
private struct SettingsWindowGround: NSViewRepresentable {
    let color: NSColor

    func makeNSView(context: Context) -> GroundView {
        GroundView(color: color)
    }

    func updateNSView(_ view: GroundView, context: Context) {
        view.color = color
    }

    final class GroundView: NSView {
        var color: NSColor {
            didSet { window?.backgroundColor = color }
        }

        init(color: NSColor) {
            self.color = color
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("GroundView is made in code only")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.backgroundColor = color
        }
    }
}
