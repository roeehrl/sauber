import AppKit
import SauberCore
import SwiftUI

/// Sauber's windows as agents see and steer them. Showing something changes what a window
/// displays and nothing else: it never brings Sauber or a window to the front, opens one or
/// takes the keyboard.
@Observable
public final class AgentWindow {
    /// How a window is there.
    enum Presence: Equatable {
        case none
        /// Minimised, on another desktop, covered, or the app is hidden.
        case hidden
        case shown
    }

    /// Main window or Settings.
    @Observable
    final class View {
        enum Kind: String, CaseIterable { case main, settings }
        let kind: Kind
        let board = AgentBoard()
        let marks = AgentMarks()
        @ObservationIgnored weak var window: NSWindow?

        init(_ kind: Kind) { self.kind = kind }

        var presence: Presence {
            guard let window, window.isVisible || window.isMiniaturized else { return .none }
            return !window.isMiniaturized && window.occlusionState.contains(.visible) && !NSApp.isHidden ? .shown : .hidden
        }

        /// Why the window must not move right now: the person is in the middle of something.
        var hold: String? {
            guard let window else { return nil }
            if board.isAsking || window.attachedSheet != nil || NSApp.modalWindow != nil { return "a question is open" }
            guard NSApp.isActive, window.isKeyWindow else { return nil }
            if window.firstResponder is NSTextView { return "the person is typing" }
            if NSEvent.pressedMouseButtons != 0 { return "the person is using the mouse" }
            return nil
        }
    }

    @ObservationIgnored private unowned let app: AppModel
    let main = View(.main)
    let settings = View(.settings)
    /// Stand in for the real windows in tests.
    @ObservationIgnored var presence: (View) -> Presence = { $0.presence }
    @ObservationIgnored var hold: (View) -> String? = { $0.hold }
    @ObservationIgnored private var keys: Any?
    @ObservationIgnored private var lastEscape = Date.distantPast

    init(app: AppModel) {
        self.app = app
    }

    var views: [View] { [main, settings] }
    var hasMarks: Bool { views.contains { !$0.marks.all.isEmpty } }
    public func clearMarks() { for view in views { view.marks.clear() } }

    // MARK: - Showing

    /// What came of a request to show or mark something. Not being able to is no error: the
    /// work does not depend on it.
    enum Answer: Equatable {
        case ok, hidden
        case held(String)
        case stopped, noView

        var word: String {
            switch self {
            case .ok: "ok"
            case .hidden: "hidden"
            case .held: "held"
            case .stopped: "stopped"
            case .noView: "no_view"
            }
        }

        var isShown: Bool { self == .ok || self == .hidden }

        var note: String {
            switch self {
            case .ok: ""
            case .hidden: "The window shows it now, but is minimised, covered or on another desktop. Carry on; do not ask for it."
            case .held(let why): "Not shown: \(why). Carry on with the work and try once more when there is a result."
            case .stopped: "Not shown: the person pressed Stop. Carry on without showing anything until they press Resume."
            case .noView: "Not shown: there is no such window open. Carry on, do not open Sauber or ask for it, and give the link in your reply."
            }
        }
    }

    func view(for screen: AgentScreen) -> View {
        if case .settings = screen { settings } else { main }
    }

    /// Whether a window may change right now.
    func check(_ view: View) -> Answer {
        if app.agents.isStopped { return .stopped }
        let presence = presence(view)
        if presence == .none { return .noView }
        if view.kind == .main, app.showsOnboarding { return .held("the first-run questions are open") }
        if let why = hold(view) { return .held(why) }
        return presence == .hidden ? .hidden : .ok
    }

    /// Takes a window to a screen.
    func show(_ route: AgentRoute) throws(AgentRefusal) -> Answer {
        let screen = try route.checked()
        let view = view(for: screen)
        let answer = check(view)
        guard answer.isShown else { return answer }
        view.marks.clear()
        try route.go(in: app)
        if let row = route.params["row"] { view.board.bringIntoSight(row: row) }
        return answer
    }

    // MARK: - Reading

    func state(_ view: View, controls: Bool) -> JSON {
        let presence = presence(view)
        guard presence != .none else { return ["window": .string(view.kind.rawValue), "open": false] }
        let route = AgentRoute.now(in: app, settings: view.kind == .settings)
        var out: [String: JSON] = [
            "window": .string(view.kind.rawValue), "open": true, "in_sight": .bool(presence == .shown), "screen": .string(route.screen),
            "params": .object(route.params.mapValues { .string($0) }), "link": .string(route.link), "marks": .count(view.marks.all.count),
        ]
        if view.kind == .main, app.showsOnboarding {
            out["cannot_change"] = "the first-run questions are open"
        } else if let why = hold(view) {
            out["cannot_change"] = .string(why)
        }
        if controls {
            let size = view.board.size
            let places = view.board.visible
            out["controls"] = .array(places.prefix(150).map { place in
                let f = place.spot.frame
                func share(_ part: CGFloat, _ whole: CGFloat) -> JSON { .double(whole > 0 ? (Double(part / whole) * 1000).rounded() / 1000 : 0) }
                return .fields([
                    "id": .string(place.id), "label": .string(String(place.label.prefix(120))), "kind": .string(place.kind.rawValue), "value": .text(place.value),
                    "area": .array([share(f.minX, size.width), share(f.minY, size.height), share(f.width, size.width), share(f.height, size.height)]),
                ])
            })
            if places.count > 150 { out["more_controls"] = .count(places.count - 150) }
        }
        return .object(out)
    }

    // MARK: - Escape

    /// Escape takes marks away; twice in a row it is Stop. Only while Sauber itself has the
    /// keyboard: this listens to the app's own events, never to the system's.
    func watchEscape() {
        guard keys == nil, NSApp != nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, let self else { return event }
            return MainActor.assumeIsolated { self.escape() } ? nil : event
        }
    }

    func stopWatchingEscape() {
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
    }

    /// Whether the key did something here and nobody else should get it.
    func escape(now: Date = Date()) -> Bool {
        let isSecond = now.timeIntervalSince(lastEscape) < 0.6
        lastEscape = now
        let agents = app.agents
        if isSecond, !agents.isStopped, hasMarks || !agents.activeSessions.isEmpty {
            agents.stop()
            return true
        }
        guard hasMarks else { return false }
        clearMarks()
        return true
    }
}

// MARK: - In the windows

extension SwiftUI.View {
    /// Lets agents show, read and mark in this window.
    func agentView(_ view: AgentWindow.View) -> some SwiftUI.View { modifier(InAgentWindow(view: view)) }
}

private struct InAgentWindow: ViewModifier {
    let view: AgentWindow.View

    func body(content: Content) -> some View {
        content
            .environment(\.agentBoard, view.board)
            .overlay { AgentMarksLayer(view: view) }
            .coordinateSpace(.named(AgentBoard.space))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { view.board.size = $0 }
            .background(WindowFinder { view.window = $0 })
    }
}

/// Finds the window its view is in.
private struct WindowFinder: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    func makeNSView(context: Context) -> Finder { Finder(found) }
    func updateNSView(_ view: Finder, context: Context) {}

    final class Finder: NSView {
        let found: (NSWindow?) -> Void

        init(_ found: @escaping (NSWindow?) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Finder is made in code only") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found(window) }
        }
    }
}
