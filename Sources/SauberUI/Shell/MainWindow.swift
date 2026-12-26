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
            SectionView(section: app.selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
