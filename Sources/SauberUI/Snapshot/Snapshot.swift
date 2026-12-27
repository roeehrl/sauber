import AppKit
import SauberCore
import SwiftUI

/// Draws every screen with the sample data and saves each as a PNG, so a change can be seen
/// without opening the app. Run it with
/// `SauberApp --snapshot <folder> [name …]`.
public enum Snapshot {
    public struct Shot {
        /// The file name without ".png".
        public let name: String
        public let size: CGSize
        public let dark: Bool
        public let view: () -> AnyView
        /// Where what moves on the screen stands.
        public var moment = StillMoment()
    }

    /// Every screen. `scripts/ci.sh screens` checks that each of these is drawn.
    public static var shots: [Shot] {
        let main = MainWindow.defaultSize
        func window(_ name: String, _ section: SectionID, phase: AppModel.Phase = .results, dark: Bool = true, developer: Bool = false,
                    _ prepare: @escaping (AppModel) -> Void = { _ in }) -> Shot {
            Shot(name: name, size: main, dark: dark) {
                let app = demoModel(phase, dark: dark, developer: developer)
                app.selection = section
                prepare(app)
                return AnyView(MainWindow().environment(app))
            }
        }
        func settings(_ name: String, _ tab: SettingsTab, _ state: UpdateModel.DemoState = .available,
                      _ prepare: @escaping (AppModel) -> Void = { _ in }) -> Shot {
            Shot(name: name, size: SettingsWindow.size, dark: true) {
                let app = demoModel(.results, dark: true)
                app.settings.value.appearance = .system
                app.settingsTab = tab
                app.updates.loadDemo(state)
                prepare(app)
                return AnyView(SettingsWindow().environment(app))
            }
        }
        return [
            window("Main", .overview) { $0.updates.loadDemo(.updated) },
            window("Ready", .overview, phase: .ready) { $0.updates.loadDemo(.question) },
            window("Scanning", .overview, phase: .scanning) { $0.updates.loadDemo(.updated) },
            window("Done", .overview, phase: .done) { $0.updates.loadDemo(.updated) },
            window("SystemJunk", .systemJunk) { $0.updates.loadDemo(.updated) },
            // The biggest app cache, and why it is safe to clear.
            window("Why", .systemJunk) {
                $0.updates.loadDemo(.updated)
                $0.systemJunk.selectedKind = .appCaches
            },
            window("Developer", .developer, developer: true) { $0.updates.loadDemo(.updated) },
            // An agent looked at what could go, and says so in the window.
            window("AgentAtWork", .developer, developer: true) {
                $0.updates.loadDemo(.updated)
                agent(in: $0, did: "clean.preview", points: true)
            },
            window("LargeFiles", .largeFiles) { $0.updates.loadDemo(.updated) },
            window("Duplicates", .duplicates) { $0.updates.loadDemo(.updated) },
            window("Applications", .applications) { $0.updates.loadDemo(.updated) },
            window("Startup", .startup) { $0.updates.loadDemo(.updated) },
            window("Maintenance", .maintenance) { $0.updates.loadDemo(.available) },
            window("DiskMap", .diskMap) { $0.updates.loadDemo(.updated) },
            window("Protection", .protection) { $0.updates.loadDemo(.updated) },
            window("Onboarding", .overview, phase: .ready) {
                $0.updates.loadDemo(.updated)
                $0.showsOnboarding = true
            },
            window("Light", .overview, dark: false) { $0.updates.loadDemo(.updated) },
            cleaning("CleanActivity", stopping: false),
            cleaning("CleanActivityStopping", stopping: true),
            guide("AccessGuide", .turnOn),
            guide("AccessGuideReopen", .reopen),
            guide("AccessGuideDone", .done),
            Shot(name: "MenuBar", size: CGSize(width: 440, height: 658), dark: true) {
                let app = demoModel(.results, dark: true)
                return AnyView(MenuBarStage().environment(app))
            },
            settings("Settings", .general),
            settings("Agents", .agents) { $0.settings.value.agentsEnabled = true },
            settings("Updates", .updates, .available),
            settings("UpdateInstalling", .updates, .installing),
            settings("UpdateDone", .updates, .updated),
        ]
    }

    /// The card a running clean shows, part of the way through.
    static func cleaning(_ name: String, stopping: Bool) -> Shot {
        Shot(name: name, size: CGSize(width: CleanActivityCard.width + 80, height: 220), dark: true,
             view: {
                 let app = demoModel(.results, dark: true, developer: true)
                 let activity = CleanActivity(
                     section: .developer, title: "Git worktrees", path: "~/Projects/worktrees/shop-agent-checkout",
                     done: 6, total: 17, freedBytes: 38_200_000_000, isStopping: stopping)
                 return AnyView(CleanActivityCard(activity: activity).padding(40).environment(app))
             },
             moment: StillMoment(turn: 0.3))
    }

    /// The panel that stands beside System Settings, at one of its steps.
    static func guide(_ name: String, _ step: AccessGuide.Step) -> Shot {
        Shot(name: name, size: CGSize(width: AccessGuideCard.width + 48, height: step == .turnOn ? 400 : 220), dark: true) {
            let app = demoModel(.ready, dark: true)
            app.accessGuide.show(step)
            return AnyView(AccessGuideCard(guide: app.accessGuide).padding(24).environment(app))
        }
    }

    static func demoModel(_ phase: AppModel.Phase, dark: Bool, developer: Bool = false) -> AppModel {
        let app = AppModel(context: .demo(developer: developer))
        app.settings.value.appearance = dark ? .dark : .light
        app.loadDemo(phase)
        return app
    }

    /// Renders the named shots (all of them if `names` is empty) into `directory`.
    /// Returns the files written.
    @discardableResult
    public static func render(to directory: URL, names: [String] = []) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written: [URL] = []
        for shot in shots where names.isEmpty || names.contains(shot.name) {
            let url = directory.appendingPathComponent(shot.name + ".png")
            try png(of: shot.view(), size: shot.size, dark: shot.dark, moment: shot.moment).write(to: url)
            written.append(url)
        }
        return written
    }

    // MARK: - A film

    /// The moments a film of the app is cut from: before a scan, the scan, what it found, why
    /// one thing can go, the clean, the user's own files, and the Developer section. `demo/make.sh` makes the films.
    static func filmShots(dark: Bool) -> [Shot] {
        func moment(_ name: String, _ section: SectionID = .overview, phase: AppModel.Phase, _ still: StillMoment = StillMoment(),
                    developer: Bool = false, _ prepare: @escaping (AppModel) -> Void = { _ in }) -> Shot {
            Shot(name: name, size: MainWindow.defaultSize, dark: dark, view: {
                let app = demoModel(phase, dark: dark, developer: developer)
                app.updates.loadDemo(.updated)
                app.selection = section
                prepare(app)
                return AnyView(MainWindow().environment(app))
            }, moment: still)
        }
        // 5 seconds of a scan and 0.9 of emptying, at 30 pictures a second.
        let scan = (0..<150).map { frame in
            let time = Double(frame) / 30
            let sweep = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.4, y: 0), endControlPoint: UnitPoint(x: 0.6, y: 1))
                .value(at: (time / 2.6).truncatingRemainder(dividingBy: 1))
            return moment(String(format: "scan-%03d", frame), phase: .scanning,
                          StillMoment(sweep: sweep, turn: (time / 0.9).truncatingRemainder(dividingBy: 1))) {
                $0.showDemoScan(at: Double(frame) / 149)
            }
        }
        let cleaning = (0..<27).map { frame in
            moment(String(format: "cleaning-%03d", frame), phase: .cleaning, StillMoment(turn: Double(frame) / 27)) {
                $0.showDemoCleaning(at: Double(frame + 1) / 27)
            }
        }
        let done = (0..<28).map { frame in
            moment(String(format: "done-%03d", frame), phase: .done,
                   StillMoment(emptied: UnitCurve.easeInOut.value(at: Double(frame) / 27)))
        }
        let own = [false, true].map { ticked in
            moment(ticked ? "own-ticked" : "own", .largeFiles, phase: .results) { app in
                app.largeFiles.applySampleTicks()
                app.largeFiles.setAllSelected(false)
                if ticked, let old = app.largeFiles.files.first(where: { $0.name.hasSuffix("Installer.dmg") }) {
                    app.largeFiles.toggle(old)
                }
            }
        }
        return [moment("ready", phase: .ready)] + scan + [
            moment("results", phase: .results),
            moment("logs", .systemJunk, phase: .results),
            moment("why", .systemJunk, phase: .results) { $0.systemJunk.selectedKind = .appCaches },
        ] + cleaning + done + own + [
            // The Mac of somebody who builds software.
            moment("developer", .developer, phase: .results, developer: true),
            moment("developer-done", .developer, phase: .results, developer: true) { app in Task { await app.developer.clean() } },
            // The same Mac, with an agent doing it.
            moment("agent-looks", .developer, phase: .results, developer: true) { agent(in: $0, did: "scan.start") },
            moment("agent-shows", .developer, phase: .results, developer: true) { agent(in: $0, did: "clean.preview", points: true) },
            moment("agent-done", .developer, phase: .results, developer: true) { app in
                agent(in: app, did: "clean.run")
                Task { await app.developer.clean() }
            },
        ]
    }

    /// An agent at work in the sample: what it did last, and its note about what can go.
    private static func agent(in app: AppModel, did command: String, points: Bool = false) {
        let agent = AgentSession(name: "Claude Code")
        app.agents.add(agent)
        agent.did(command)
        guard points else { return }
        app.agents.window.main.marks.add([AgentMark(
            shape: .arrow, color: .green, at: .area(CGRect(x: 0.0355, y: 0.086, width: 0.518, height: 0.038)),
            from: .point(CGPoint(x: 0.7, y: 0.066)),
            text: "164.7 GB can go. 28.7 GB of that is worktrees already merged.")])
    }

    /// Draws the film's moments into `directory`.
    public static func renderFilm(to directory: URL, dark: Bool) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for shot in filmShots(dark: dark) {
            try autoreleasepool {
                try png(of: shot.view(), size: shot.size, dark: shot.dark, moment: shot.moment)
                    .write(to: directory.appendingPathComponent(shot.name + ".png"))
            }
        }
    }

    /// One view drawn into a PNG. The view is put in a window that is never shown.
    public static func png(of view: AnyView, size: CGSize, dark: Bool, moment: StillMoment = StillMoment()) throws -> Data {
        let hosting = NSHostingView(rootView: view.environment(\.stillMoment, moment).frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = SharpWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        // Give SwiftUI a few turns of the run loop to settle: canvases and lazy stacks draw late.
        for _ in 0..<6 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            hosting.layoutSubtreeIfNeeded()
        }
        let scale = window.backingScaleFactor
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )?.retagging(with: .sRGB) else { throw SnapshotError.cannotDraw }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.close()
        guard let data = rep.representation(using: .png, properties: [:]) else { throw SnapshotError.cannotDraw }
        return data
    }

    public enum SnapshotError: Error { case cannotDraw }
}

/// Two pixels to a point whatever display is connected, so that the pictures are the same on
/// every Mac.
private final class SharpWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

/// The menu bar popover on a stand-in desktop.
private struct MenuBarStage: View {
    var body: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(colors: [.hex(0x262B31), .hex(0x14171A), .hex(0x0C0D0F)], startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 4) {
                item { SBIcon(.net, size: 15) }
                item { SBIcon(.search, size: 15) }
                item(on: true) { MenuBarGlyph(size: 14) }
                item { SBIcon(.sliders, size: 15) }
                Text("Sat 26 Dec  09:42").padding(.horizontal, 6).monospacedDigit()
            }
            .font(.sb(12.5, .medium))
            .foregroundStyle(Theme.dark.ink)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .frame(height: 30)
            .background(.white.opacity(0.06))
            .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.06)).frame(height: 1) }
            MenuBarPopover()
                .background(Color.hex(0x1B1E22, 0.9), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.13), lineWidth: 1))
                .padding(.top, 38)
                .padding(.trailing, 12)
        }
    }

    private func item(on: Bool = false, @ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(on ? .white.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
