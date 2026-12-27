import AppKit
import SauberCore
import SauberUI
import SwiftUI
import UserNotifications

/// Start-up. `--snapshot <folder> [name …]` draws the screens to PNG files and quits, and
/// `--film <folder> [light]` the moments of the demo film;
/// `--demo` opens the app on sample data; `--agent` opens it without a window, for an agent; `--scheduled-scan` is the weekly scan, which the
/// launch agent starts; without options it opens the app.
@main
enum Main {
    static let usage = """
        usage: Sauber                               open the app
               Sauber --demo                        open it on sample data; touches nothing
               Sauber --snapshot <folder> [name …]  draw the screens to PNG files
               Sauber --film <folder> [light]       draw the moments of the demo film to PNG files
               Sauber --scheduled-scan              the weekly scan: no window, a notification

        The command line tool is Sauber.app/Contents/Resources/bin/sauber.
        """

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "--snapshot" where args.count > 1:
            snapshot(to: args[1], names: Array(args.dropFirst(2)))
        case "--film" where args.count == 2 || (args.count == 3 && args[2] == "light"):
            film(to: args[1], dark: args.count == 2)
        case "--help", "-h":
            print(usage)
        case ScheduledScan.option where args.count == 1:
            scheduledScan()
        case "--snapshot", "--film", ScheduledScan.option:
            fail(usage, status: 2)
        // macOS and Xcode pass options of their own ("-psn_…", "-NSDocument…"): one dash.
        case let option? where option.hasPrefix("--") && !["--demo", AgentRelay.launchArgument].contains(option):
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

    private static func film(to folder: String, dark: Bool) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        do {
            try Snapshot.renderFilm(to: URL(fileURLWithPath: folder), dark: dark)
        } catch {
            fail("film failed: \(error)", status: 1)
        }
    }

    /// The weekly scan. It is the app's own program that does it, so it has the app's Full Disk
    /// Access and its notification is Sauber's, but nothing of it shows: no window, no Dock
    /// icon. Ends with the scan's exit status.
    private static func scheduledScan() -> Never {
        // As long as there is no NSApplication, macOS does not count this program as an open
        // Sauber. That matters: opening Sauber during the scan would otherwise go to this
        // program, which has nothing to show, and fail.
        let context = AppContext.commandLine(helper: HelperFactory.make())
        let env = context.env
        let cli = SauberCLI(context: context, notify: { notice in
            // The scan is done. Notification Centre deals with an app, so be one now, without
            // a Dock icon, for the moment it takes.
            await MainActor.run { _ = NSApplication.shared.setActivationPolicy(.prohibited) }
            await UserNotifier.post(notice, env: env)
        })
        let work = Task.detached { await cli.run(ScheduledScan.command) }
        let signals = StopSignals(stopping: work)
        Task.detached { exit(await work.value) }
        // Notification Centre and AppKit need the main run loop to turn. The port keeps it
        // from ending for want of something to wait for.
        RunLoop.main.add(Port(), forMode: .default)
        while true {
            withExtendedLifetime(signals) { _ = RunLoop.main.run(mode: .default, before: .distantFuture) }
        }
    }

    private static func fail(_ text: String, status: Int32) -> Never {
        FileHandle.standardError.write(Data((text + "\n").utf8))
        exit(status)
    }
}

/// Owns the model, so that start-up work does not depend on a window being open.
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model: AppModel
    /// An agent opened Sauber: no window and no Dock icon until somebody opens one.
    static let isForAgent = CommandLine.arguments.contains(AgentRelay.launchArgument)

    override init() {
        let demo = CommandLine.arguments.contains("--demo")
        model = AppModel(context: demo ? .demo(developer: CommandLine.arguments.contains("--developer")) : .live(helper: HelperFactory.make()))
        if demo { model.loadDemo(.results) }
        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard Self.isForAgent else { return }
        NSApplication.shared.setActivationPolicy(.accessory)
        model.agents.isOnlyForAgents = true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.agents.lastAgentLeft = { [weak self] in self?.endIfNobodyNeedsIt() }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowOpened), name: NSWindow.didBecomeMainNotification, object: nil)
        // Outside an app bundle there is no Notification Centre to talk to.
        if !model.context.isDemo, AppInfo.appBundleURL != nil { UNUserNotificationCenter.current().delegate = self }
        Task { await model.start() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.becameActive()
    }

    /// macOS keeps quiet about an app that is in front. The weekly scan's notice counts then too.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard model.endsWithLastWindow else { return false }
        guard model.agents.needsTheApp else { return true }
        // It goes on in the background and ends with the last agent.
        model.agents.isOnlyForAgents = true
        sender.setActivationPolicy(.accessory)
        return false
    }

    /// Opened from the Dock, Finder or a link while it was running for an agent.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        belongToThePerson()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.agents.close()
    }

    @objc private func windowOpened() { belongToThePerson() }

    private func belongToThePerson() {
        guard model.agents.isOnlyForAgents else { return }
        model.agents.isOnlyForAgents = false
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate()
    }

    private func endIfNobodyNeedsIt() {
        guard model.endsWithLastWindow, !NSApplication.shared.windows.contains(where: { $0.canBecomeMain && $0.isVisible }) else { return }
        NSApplication.shared.terminate(nil)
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
                .onOpenURL { model.open($0) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(MainWindow.defaultSize)
        .defaultLaunchBehavior(AppDelegate.isForAgent ? .suppressed : .automatic)
        .restorationBehavior(AppDelegate.isForAgent ? .disabled : .automatic)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.openSettings(model.settingsTab) }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .appInfo) {
                if model.edition.has(.updater) {
                    Button("Check for Updates…") {
                        model.openSettings(.updates)
                        Task { await model.updates.checkNow() }
                    }
                }
            }
            CommandGroup(replacing: .newItem) {}
            if model.edition.has(.agents) {
                CommandMenu("Agents") {
                    Button(model.agents.isStopped ? L("Let Agents Resume") : L("Stop Agents")) {
                        if model.agents.isStopped { model.agents.resume() } else { model.agents.stop() }
                    }
                    Button("Clear Marks") { model.agents.window.clearMarks() }
                    Divider()
                    Button("Agent Settings…") { model.openSettings(.agents) }
                }
            }
        }

        Window("Sauber Settings", id: "settings") {
            SettingsWindow()
                .environment(model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .restorationBehavior(AppDelegate.isForAgent ? .disabled : .automatic)

        MenuBarExtra(isInserted: Binding(
            get: { model.settings.value.showMenuBarItem },
            // SwiftUI writes the value back each time it looks at the scenes. Taking that for a
            // change would have it look again, without end.
            set: { if model.settings.value.showMenuBarItem != $0 { model.settings.value.showMenuBarItem = $0 } }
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
