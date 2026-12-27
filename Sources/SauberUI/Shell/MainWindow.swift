import SauberCore
import SwiftUI

/// The main window: the sidebar and the section that is selected.
public struct MainWindow: View {
    @Environment(AppModel.self) private var app

    public static let defaultSize = CGSize(width: 1280, height: 820)
    public static let minimumSize = CGSize(width: 1100, height: 700)

    public init() {}

    public var body: some View {
        Themed(appearance: app.settings.value.appearance) {
            MainWindowBody()
        }
        .environment(\.byteUnits, app.settings.value.units)
    }
}

private struct MainWindowBody: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 0) {
            Sidebar()
            VStack(spacing: 0) {
                if AgentBar.isNeeded(app.agents) {
                    AgentBar().padding(.init(top: 8, leading: 37, bottom: 0, trailing: 37))
                }
                SectionView(section: app.selection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(MarkedByAgents(view: app.context.isDemo && !app.agents.window.hasMarks ? nil : app.agents.window.main))
                    // What a clean is doing while it runs, over the section it runs in.
                    .overlay(alignment: .bottom) {
                        if app.showsCleanActivity, let activity = app.cleanActivity {
                            CleanActivityCard(activity: activity)
                                .padding(.bottom, 88)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(.easeOut(duration: 0.25), value: app.showsCleanActivity)
            }
        }
        .background(t.bg)
        .ignoresSafeArea()
        .overlay {
            if app.showsOnboarding {
                OnboardingSheet()
            }
        }
        .frame(minWidth: MainWindow.minimumSize.width, minHeight: MainWindow.minimumSize.height)
    }
}

/// Agents can point in this part of the window. Not in the sample data's, where there are none
/// but for the picture that shows one at work.
struct MarkedByAgents: ViewModifier {
    let view: AgentWindow.View?

    func body(content: Content) -> some View {
        if let view { content.agentView(view) } else { content }
    }
}

/// The screen of one section.
public struct SectionView: View {
    let section: SectionID

    public init(section: SectionID) {
        self.section = section
    }

    public var body: some View {
        switch section {
        case .overview: OverviewScreen()
        case .systemJunk: SystemJunkScreen()
        case .developer: DeveloperScreen()
        case .largeFiles: LargeFilesScreen()
        case .duplicates: DuplicatesScreen()
        case .applications: ApplicationsScreen()
        case .startup: StartupScreen()
        case .maintenance: MaintenanceScreen()
        case .diskMap: DiskMapScreen()
        case .protection: ProtectionScreen()
        }
    }
}
