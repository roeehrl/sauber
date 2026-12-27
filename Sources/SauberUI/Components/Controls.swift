import SauberCore
import SwiftUI

// MARK: - Checkbox

public enum CheckState: Sendable, Equatable {
    case on, off, mixed

    public init(_ on: Bool) { self = on ? .on : .off }
}

/// A 16-point checkbox: on, off, or mixed when only part of a group is selected.
public struct SBCheckbox: View {
    @Environment(\.theme) private var t
    let state: CheckState
    let label: String
    let size: CGFloat
    let action: () -> Void

    public init(_ state: CheckState, label: String, size: CGFloat = 16, action: @escaping () -> Void) {
        self.state = state
        self.label = label
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(state == .off ? t.checkOff : t.accent)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(state == .off ? t.checkLine : .clear, lineWidth: 1)
                if state != .off {
                    Image(systemName: state == .on ? "checkmark" : "minus")
                        .font(.system(size: size * 0.56, weight: .heavy))
                        .foregroundStyle(t.accentInk)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(state == .on ? L("selected") : state == .mixed ? L("partly selected") : L("not selected"))
        .accessibilityAddTraits(.isToggle)
    }
}

// MARK: - Switch

public struct SBSwitch: View {
    @Environment(\.theme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var isOn: Bool
    let label: String

    public init(_ isOn: Binding<Bool>, label: String) {
        self._isOn = isOn
        self.label = label
    }

    public var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { isOn.toggle() }
        } label: {
            Capsule(style: .circular)
                .fill(isOn ? t.accent : t.switchOff)
                .frame(width: 36, height: 22)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(t.knob)
                        .frame(width: 18, height: 18)
                        .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
                        .padding(2)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? L("on") : L("off"))
        .accessibilityAddTraits(.isToggle)
        .agentPlace(.button, label, value: isOn ? "on" : "off")
    }
}

// MARK: - Segmented control

public struct SBSegment<ID: Hashable>: Identifiable {
    public let id: ID
    public let title: String
    public let count: String?

    public init(_ id: ID, _ title: String, count: String? = nil) {
        self.id = id
        self.title = title
        self.count = count
    }
}

/// A capsule of choices, each with an optional count.
public struct SBSegmented<ID: Hashable>: View {
    @Environment(\.theme) private var t
    let segments: [SBSegment<ID>]
    @Binding var selection: ID
    let label: String

    public init(_ segments: [SBSegment<ID>], selection: Binding<ID>, label: String = L("View")) {
        self.segments = segments
        self._selection = selection
        self.label = label
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(segments) { seg in
                let on = seg.id == selection
                Button {
                    selection = seg.id
                } label: {
                    HStack(spacing: 6) {
                        Text(seg.title).foregroundStyle(on ? t.ink : t.ink2)
                        if let count = seg.count {
                            Text(count).foregroundStyle(on ? t.ink2 : t.ink3).tabular()
                        }
                    }
                    .font(.sb(12.5, .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(on ? t.glassOn : .clear, in: Capsule(style: .circular))
                    .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .agentPlace(.tab, seg.title, value: on ? "selected" : nil)
            }
        }
        .padding(2)
        .background(t.glass, in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(t.glassLine, lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

// MARK: - Search field

public struct SBSearchField: View {
    @Environment(\.theme) private var t
    @Binding var text: String
    let placeholder: String
    let width: CGFloat

    public init(_ text: Binding<String>, placeholder: String = L("Search"), width: CGFloat = 190) {
        self._text = text
        self.placeholder = placeholder
        self.width = width
    }

    public var body: some View {
        HStack(spacing: 7) {
            SBIcon(.search, size: 15).foregroundStyle(t.ink3)
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(t.ink3))
                .textFieldStyle(.plain)
                .font(.sb(12.5))
                .foregroundStyle(t.ink)
                .accessibilityLabel(placeholder)
        }
        .padding(.horizontal, 11)
        .frame(width: width, height: 30)
        .background(t.glass, in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(t.glassLine, lineWidth: 1))
    }
}

// MARK: - Menu button ("Over 1 GB ⌄")

/// A capsule that opens a menu of choices and shows the current one.
public struct SBMenuButton<ID: Hashable>: View {
    @Environment(\.theme) private var t
    let options: [(id: ID, title: String)]
    @Binding var selection: ID
    let label: String

    public init(_ options: [(id: ID, title: String)], selection: Binding<ID>, label: String) {
        self.options = options
        self._selection = selection
        self.label = label
    }

    public var body: some View {
        Menu {
            ForEach(options, id: \.id) { option in
                Button(option.title) { selection = option.id }
            }
        } label: {
            SBMenuLabel(options.first { $0.id == selection }?.title ?? "")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(label)
        .agentPlace(.button, label, value: options.first { $0.id == selection }?.title)
    }
}

/// The look of a menu capsule, for places that need the shape without the menu.
public struct SBMenuLabel: View {
    @Environment(\.theme) private var t
    let title: String

    public init(_ title: String) { self.title = title }

    public var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.sb(12.5, .medium)).foregroundStyle(t.ink).lineLimit(1)
            SBIcon(.chevronDown, size: 12).foregroundStyle(t.ink3)
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(height: 28)
        .background(t.glass, in: Capsule(style: .circular))
        .overlay(Capsule(style: .circular).strokeBorder(t.glassLine, lineWidth: 1))
        .contentShape(Capsule(style: .circular))
    }
}

// MARK: - Small pieces

public enum Tone: Sendable {
    case neutral, accent, amber, red

    public init(_ tone: Attention.Tone) {
        self = switch tone {
        case .neutral: .neutral
        case .accent: .accent
        case .amber: .amber
        case .red: .red
        }
    }

    func colors(_ t: Theme) -> (fg: Color, bg: Color) {
        switch self {
        case .neutral: (t.ink2, t.glass)
        case .accent: (t.accentText, t.accentSoft)
        case .amber: (t.amber, t.amberSoft)
        case .red: (t.red, t.redSoft)
        }
    }
}

/// A small rounded label: "2 new", "Holds data", "✓ Clear".
public struct Pill: View {
    @Environment(\.theme) private var t
    let text: String
    let tone: Tone
    let icon: Icon?

    public init(_ text: String, tone: Tone = .neutral, icon: Icon? = nil) {
        self.text = text
        self.tone = tone
        self.icon = icon
    }

    public var body: some View {
        let c = tone.colors(t)
        HStack(spacing: 5) {
            if let icon { SBIcon(icon, size: 12, weight: .bold) }
            Text(text).lineLimit(1)
        }
        .font(.sb(11.5, .medium))
        .foregroundStyle(c.fg)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(c.bg, in: Capsule(style: .circular))
        .fixedSize()
    }
}

/// Small capitals above a headline.
public struct Eyebrow: View {
    @Environment(\.theme) private var t
    let text: String
    let color: Color?

    public init(_ text: String, color: Color? = nil) {
        self.text = text
        self.color = color
    }

    public var body: some View {
        Text(text.uppercased())
            .font(.sb(11, .semibold))
            .kerning(0.66)
            .foregroundStyle(color ?? t.ink3)
    }
}

/// An icon on a soft rounded square.
public struct IconTile: View {
    @Environment(\.theme) private var t
    let icon: Icon
    let size: CGFloat
    let tone: Tone

    public init(_ icon: Icon, size: CGFloat = 30, tone: Tone = .neutral) {
        self.icon = icon
        self.size = size
        self.tone = tone
    }

    public var body: some View {
        let c = tone.colors(t)
        SBIcon(icon, size: (size * 0.6).rounded())
            .foregroundStyle(c.fg)
            .frame(width: size, height: size)
            .background(c.bg, in: RoundedRectangle(cornerRadius: (size * 0.28).rounded(), style: .continuous))
    }
}

/// The card everything sits on: panel colour, hairline border, 14-point corners.
public struct Panel<Content: View>: View {
    @Environment(\.theme) private var t
    let padding: CGFloat
    let content: Content

    public init(padding: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .background(t.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(t.line, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A hairline between rows.
public struct Hairline: View {
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        Rectangle().fill(t.line).frame(height: 1)
    }
}

/// Label and value pairs, one per line: "Size … 7.9 GB".
public struct KeyValueList: View {
    @Environment(\.theme) private var t
    let pairs: [(String, String)]

    public init(_ pairs: [(String, String)]) {
        self.pairs = pairs
    }

    public var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                HStack(spacing: 12) {
                    Text(pair.0).foregroundStyle(t.ink3).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(pair.1).foregroundStyle(t.ink).tabular().multilineTextAlignment(.trailing)
                }
                .font(.sb(12))
                .frame(minHeight: 26)
            }
        }
    }
}

/// The small turning ring that says "working".
public struct Spinner: View {
    @Environment(\.theme) private var t
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stillMoment) private var still
    let size: CGFloat
    @State private var turning = false

    public init(size: CGFloat = 16) {
        self.size = size
    }

    public var body: some View {
        ZStack {
            Circle().stroke(t.line2, lineWidth: size * 0.1)
            Circle().trim(from: 0, to: 0.25)
                .stroke(t.accentText, style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round))
                .rotationEffect(.degrees(still.map { $0.turn * 360 } ?? (turning ? 360 : 0)))
        }
        .padding(size * 0.14)
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion, still == nil else { return }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { turning = true }
        }
        .accessibilityLabel("Working")
    }
}

/// A thin bar that shows a share of something.
public struct SizeBar: View {
    @Environment(\.theme) private var t
    let fraction: Double
    let color: Color?
    let width: CGFloat

    public init(_ fraction: Double, color: Color? = nil, width: CGFloat = 64) {
        self.fraction = fraction
        self.color = color
        self.width = width
    }

    public var body: some View {
        Capsule(style: .circular).fill(t.free)
            .frame(width: width, height: 4)
            .overlay(alignment: .leading) {
                Capsule(style: .circular).fill(color ?? t.keep3).frame(width: max(width * min(max(fraction, 0), 1), 0), height: 4)
            }
            .accessibilityHidden(true)
    }
}

/// A status glyph for rows that carry a state instead of a checkbox.
public struct StatusDot: View {
    public enum Kind: Sendable { case idle, busy, done }

    @Environment(\.theme) private var t
    let kind: Kind

    public init(_ kind: Kind) { self.kind = kind }

    public var body: some View {
        Group {
            switch kind {
            case .done:
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(t.accentText)
                    .accessibilityLabel("Done")
            case .busy:
                Spinner(size: 16)
            case .idle:
                Circle().fill(t.line2).frame(width: 6, height: 6).accessibilityHidden(true)
            }
        }
        .frame(width: 16, height: 16)
    }
}

public extension View {
    /// A row that lights up under the pointer.
    func hoverRow() -> some View { modifier(HoverRow()) }
}

private struct HoverRow: ViewModifier {
    @Environment(\.theme) private var t
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(hovering ? t.hover : .clear)
            .onHover { hovering = $0 }
    }
}
