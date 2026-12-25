import AppKit
import SauberCore
import SauberUI
import SwiftUI

/// Start-up. `--snapshot <folder> [name …]` draws the screens to PNG files and quits;
/// `--demo` opens the app on sample data; without options it opens the app.
@main
enum Main {
    static let usage = """
        usage: Sauber                               open the app
               Sauber --demo                        open it on sample data; touches nothing
               Sauber --snapshot <folder> [name …]  draw the screens to PNG files

        The command line tool is Sauber.app/Contents/Resources/bin/sauber.
        """

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "--snapshot" where args.count > 1:
            snapshot(to: args[1], names: Array(args.dropFirst(2)))
        case "--help", "-h":
            print(usage)
        case "--snapshot":
            fail(usage, status: 2)
        // macOS and Xcode pass options of their own ("-psn_…", "-NSDocument…"): one dash.
        case let option? where option.hasPrefix("--") && option != "--demo":
            fail("Sauber: unknown option \(option)\n\(usage)", status: 2)
        default:
            SauberApplication.main()
        }
    }

    private static func snapshot(to folder: String, names: [String]) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        do {
            for file in try Snapshot.render(to: URL(fileURLWithPath: folder), names: names) { print(file.path) }
        } catch {
            fail("snapshot failed: \(error)", status: 1)
        }
    }

    private static func fail(_ text: String, status: Int32) -> Never {
        FileHandle.standardError.write(Data((text + "\n").utf8))
        exit(status)
    }
}

/// Owns the model, so that start-up work does not depend on a window being open.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel

    override init() {
        let demo = CommandLine.arguments.contains("--demo")
        model = AppModel(context: demo ? .demo() : .live(helper: HelperFactory.make()))
        if demo { model.loadDemo(.results) }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await model.start() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !model.context.isDemo else { return }
        // The user may have come back from System Settings, or freed space elsewhere.
        model.access.refresh()
        model.refreshVolume()
    }

    /// Without the menu bar item there would be no way back to the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !model.settings.value.showMenuBarItem && !model.isBusy
    }
}

struct SauberApplication: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        let model = delegate.model

        Window("Sauber", id: "main") {
            MainWindow()
                .opensWindows()
                .environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(MainWindow.defaultSize)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.openSettings(model.settingsTab) }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    model.openSettings(.updates)
                    Task { await model.updates.checkNow() }
                }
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
                .opensWindows()
                .environment(model)
        } label: {
            MenuBarLabel()
                .opensWindows()
                .environment(model)
        }
        .menuBarExtraStyle(.window)
    }
}
