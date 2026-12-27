import AppKit
import Observation
import SauberCore
import SwiftUI

/// Stays with the user while Full Disk Access is turned on: opens System Settings at the
/// right page, keeps a small panel beside its window that says what to do there, looks for
/// the access once a second, and goes on by itself when it is there.
@Observable
public final class AccessGuideController {
    /// What the panel says now.
    public private(set) var step: AccessGuide.Step = .turnOn
    /// The guide is under way.
    public private(set) var isRunning = false
    /// Reopening was asked for and could not be done from here; the panel then says to do
    /// it by hand.
    public private(set) var cannotReopen = false

    /// macOS asks a second question after the switch (macOS 27.3 and later).
    public let asksWhatToReach: Bool
    /// The app to drag into the list, when Sauber runs from one.
    public let appBundle: URL?

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private var saidItIsOn = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var sawSettings = false

    /// What the guide asks of the Mac. Tests put their own here.
    @ObservationIgnored var system = System()

    struct System {
        /// The frame of the System Settings window, in the coordinates windows are placed
        /// in, or nil when it has none on the screen.
        var settingsFrame: () -> CGRect? = { AccessGuideController.settingsWindowFrame() }
        /// Opens System Settings at Full Disk Access.
        var openSettings: (AppModel) -> Void = { $0.access.open(.fullDiskAccess) }
        /// The bundle identifier of the app in front.
        var frontApp: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        /// Opens Sauber again and quits this copy. False when that cannot be done.
        var reopen: (AppModel) -> Bool = { $0.updates.reopenAsIs() }
        /// Brings Sauber to the front.
        var activate: () -> Void = { NSApplication.shared.activate() }
        /// Draws the panel. False in tests, which have no screen.
        var showsPanel = true
        /// How long the tick of the guide is, and how long "done" stays up.
        var tick: Duration = .milliseconds(250)
        var doneFor: Duration = .milliseconds(1600)
    }

    public init(app: AppModel) {
        self.app = app
        asksWhatToReach = AccessGuide.asksWhatToReach(ProcessInfo.processInfo.operatingSystemVersion)
        let bundle = Bundle.main.bundleURL
        appBundle = bundle.pathExtension == "app" ? bundle : nil
    }

    // MARK: - What the user does

    /// Opens System Settings at Full Disk Access and starts the guide beside it.
    public func start() {
        guard !app.context.isDemo, app.edition.has(.fullDiskAccess) else { return }
        system.openSettings(app)
        guard !isRunning else { return }
        isRunning = true
        saidItIsOn = false
        cannotReopen = false
        sawSettings = false
        app.access.probe()
        updateStep()
        loop = Task { [weak self] in await self?.run() }
    }

    /// The user says the switch is on while Sauber is still kept out.
    public func saysItIsOn() {
        saidItIsOn = true
        app.access.probe()
        updateStep()
    }

    /// Back from "reopen" to the switch.
    public func back() {
        saidItIsOn = false
        cannotReopen = false
        updateStep()
    }

    /// Opens Sauber again, so macOS lets it in.
    public func reopen() {
        if !system.reopen(app) { cannotReopen = true }
    }

    /// Ends the guide and takes the panel away. System Settings stays as it is.
    public func stop() {
        loop?.cancel()
        loop = nil
        isRunning = false
        panel?.orderOut(nil)
        panel = nil
    }

    /// Puts the panel at one step, for the pictures of it.
    func show(_ step: AccessGuide.Step) {
        self.step = step
    }

    // MARK: - The loop

    private func run() async {
        var ticks = 0
        while !Task.isCancelled, isRunning {
            if ticks % 4 == 0 {
                app.access.probe()
                updateStep()
            }
            ticks += 1
            if step == .done {
                await finish()
                return
            }
            let frame = system.settingsFrame()
            if frame != nil { sawSettings = true }
            // System Settings was closed: the user is done with it, one way or the other.
            if frame == nil, sawSettings, system.frontApp() != AccessGuide.settingsBundleID {
                stop()
                return
            }
            place(beside: frame)
            try? await Task.sleep(for: system.tick)
        }
    }

    private func updateStep() {
        let access: AccessProbe.Result = switch app.access.fullDiskAccess {
        case .granted: .granted
        case .missing: .missing
        case .unknown: .unknown
        }
        let next = AccessGuide.step(access: access, saidItIsOn: saidItIsOn)
        if next != step { step = next }
    }

    /// Access is there: says so for a moment, then brings Sauber forward and starts what
    /// was waiting for it.
    private func finish() async {
        place(beside: system.settingsFrame(), always: true)
        try? await Task.sleep(for: system.doneFor)
        stop()
        system.activate()
        if app.showsOnboarding { app.finishFirstRun() }
    }

    // MARK: - The panel

    private func place(beside settings: CGRect?, always: Bool = false) {
        guard system.showsPanel else { return }
        let shows = always || AccessGuide.showsPanel(
            settingsIsOpen: settings != nil, frontApp: system.frontApp(), own: Bundle.main.bundleIdentifier)
        guard shows else {
            panel?.orderOut(nil)
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let size = panel.contentView?.fittingSize ?? panel.frame.size
        let screen = Self.screen(for: settings) ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let origin: CGPoint = if let settings {
            AccessGuide.panelOrigin(settings: settings, panel: size, screen: area)
        } else {
            CGPoint(x: area.maxX - size.width - AccessGuide.gap, y: area.maxY - size.height - AccessGuide.gap)
        }
        let frame = CGRect(origin: origin, size: size)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func makePanel() -> NSPanel {
        // It never takes the keyboard from System Settings, and floats over its window.
        let panel = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: AccessGuideCard.width, height: 300),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.setAccessibilityLabel(L("Full Disk Access"))
        let card = Themed(appearance: app.settings.value.appearance) {
            AccessGuideCard(guide: self)
        }
        panel.contentView = NSHostingView(rootView: card)
        return panel
    }

    // MARK: - System Settings' window

    /// The frame of the largest window System Settings has on the screen. macOS gives every
    /// app the frames of the windows on the screen; their titles and contents it does not,
    /// and the guide needs neither.
    static func settingsWindowFrame() -> CGRect? {
        let ids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: AccessGuide.settingsBundleID)
            .map { Int($0.processIdentifier) })
        guard !ids.isEmpty,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
              as? [[String: Any]],
              let height = NSScreen.screens.first?.frame.height
        else { return nil }
        let frames: [CGRect] = windows.compactMap { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? Int, ids.contains(owner),
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 200, frame.height > 200
            else { return nil }
            return AccessGuide.flipped(frame, mainScreenHeight: height)
        }
        return frames.max { $0.width * $0.height < $1.width * $1.height }
    }

    /// The screen most of a frame lies on.
    private static func screen(for frame: CGRect?) -> NSScreen? {
        guard let frame else { return nil }
        return NSScreen.screens.max {
            let a = $0.frame.intersection(frame), b = $1.frame.intersection(frame)
            return a.width * a.height < b.width * b.height
        }
    }
}
