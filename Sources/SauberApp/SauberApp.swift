import AppKit
import SauberCore
import SauberUI
import SwiftUI

/// Start-up. `--snapshot <folder> [name …]` draws the screens to PNG files and quits;
/// `--demo` opens the app on sample data; anything else opens the app.
@main
enum Main {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            do {
                let files = try Snapshot.render(to: URL(fileURLWithPath: args[i + 1]), names: Array(args[(i + 2)...]))
                for f in files { print(f.path) }
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("snapshot failed: \(error)\n".utf8))
                exit(1)
            }
        }
        SauberApplication.main()
    }
}

struct SauberApplication: App {
    @State private var model: AppModel

    init() {
        let demo = CommandLine.arguments.contains("--demo")
        let model = AppModel(context: demo ? .demo() : .live(helper: HelperFactory.make()))
        if demo { model.loadDemo(.results) }
        _model = State(initialValue: model)
    }

    var body: some Scene {
        Window("Sauber", id: "main") {
            RootView()
                .environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(MainWindow.defaultSize)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                SettingsCommand()
            }
            CommandGroup(replacing: .newItem) {}
        }

        Window("Sauber Settings", id: "settings") {
            SettingsWindow()
                .environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)

        MenuBarExtra(isInserted: Binding(
            get: { model.settings.value.showMenuBarItem },
            set: { model.settings.value.showMenuBarItem = $0 }
        )) {
            MenuBarPopover()
                .environment(model)
        } label: {
            MenuBarGlyph(size: 16)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The main window's root: wires "open Settings" to the Settings window and starts the
/// things that run once.
private struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MainWindow()
            .task {
                model.openSettings = { tab in
                    model.settingsTab = tab
                    openWindow(id: "settings")
                    NSApp.activate()
                }
                guard !model.context.isDemo else { return }
                model.access.refresh()
                if !model.settings.value.hasFinishedFirstRun, model.access.fullDiskAccess != .granted {
                    model.showsOnboarding = true
                }
                await model.context.log.prune(olderThanDays: model.settings.value.logRetentionDays)
                await model.updates.start()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.access.refresh()
                model.refreshVolume()
            }
    }
}

private struct SettingsCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") {
            openWindow(id: "settings")
        }
        .keyboardShortcut(",", modifiers: .command)
    }
}
