import AppKit
import SauberCore
import SwiftUI

// MARK: - What other parts can tell the popover

/// A startup model that can name the items that appeared since the last scan. The popover
/// lists the names when the model offers them and falls back to the count when it does not.
public protocol NewStartupItemsNaming {
    /// Names of the startup items that are new, as the Startup Items screen shows them.
    var newStartupItemNames: [String] { get }
}

/// An update model that can describe the release that is waiting. The popover shows the
/// line when the model offers it.
public protocol WaitingUpdateDescribing {
    /// "Released 23 Dec, 18 MB"
    var waitingUpdateDetail: String? { get }
}

// MARK: - Live figures

/// One of the three live figures: a label, the figure, a thin bar and a line of detail.
struct LiveCell: View {
    @Environment(\.theme) private var t
    let label: String
    let value: String
    let detail: String
    /// How full the bar is, 0 to 1.
    let fraction: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.sb(11.5)).foregroundStyle(t.ink3).frame(height: 15.5, alignment: .leading)
            Text(value).font(.sb(15, .semibold)).tabular().frame(height: 20.25, alignment: .leading)
            Capsule().fill(t.free)
                .frame(height: 3)
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Capsule().fill(t.keep3)
                            .frame(width: geo.size.width * min(max(fraction, 0), 1))
                    }
                }
                .clipShape(Capsule())
                .accessibilityHidden(true)
            Text(detail).font(.sb(11.5)).foregroundStyle(t.ink3).frame(height: 15.5, alignment: .leading)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(value), \(detail)")
    }
}

// MARK: - Notices

/// A line under the figures: an icon, what is the matter, and one thing to do about it.
struct NoticeRow<Action: View>: View {
    @Environment(\.theme) private var t
    let icon: Icon
    let tone: Tone
    let title: String
    let detail: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 11) {
            IconTile(icon, size: 30, tone: tone)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.sb(13, .medium)).frame(height: 17.5, alignment: .leading)
                Text(detail).font(.sb(11.5)).foregroundStyle(t.ink3).frame(height: 15.5, alignment: .leading)
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .layoutPriority(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(spacing: 6) { action }
                .fixedSize()
        }
        .frame(minHeight: 44)
    }
}

/// "Working" with a word beside it, where a button was.
struct BusyLabel: View {
    @Environment(\.theme) private var t
    let text: String

    var body: some View {
        HStack(spacing: 7) {
            Spinner(size: 14)
            Text(text).font(.sb(12, .medium)).foregroundStyle(t.ink2)
        }
        .padding(.horizontal, 4)
        .frame(height: 26)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Knowing when the popover is on screen

/// Tells whether the window a view sits in is on screen. The menu bar keeps the popover's
/// window around after it closes, so appearing and disappearing alone do not say when it
/// is open; the window's own visibility does.
struct WindowVisibility: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> Probe {
        Probe(onChange: onChange)
    }

    func updateNSView(_ view: Probe, context: Context) {
        view.onChange = onChange
    }

    static func dismantleNSView(_ view: Probe, coordinator: ()) {
        view.stopWatching()
    }

    final class Probe: NSView {
        var onChange: (Bool) -> Void
        private var observer: (any NSObjectProtocol)?
        private var lastReported: Bool?

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("WindowVisibility.Probe is only made in code")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            guard let window else {
                report(false)
                return
            }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                // Delivered on the main queue, which is where views live.
                MainActor.assumeIsolated {
                    guard let self, let window = self.window else { return }
                    self.report(window.occlusionState.contains(.visible))
                }
            }
            if window.occlusionState.contains(.visible) { report(true) }
        }

        func stopWatching() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }

        private func report(_ visible: Bool) {
            guard lastReported != visible else { return }
            lastReported = visible
            // AppKit can say this in the middle of a view update, where changing what a
            // view shows is not allowed. The news is passed on right after, in order.
            let onChange = onChange
            Task { onChange(visible) }
        }
    }
}
