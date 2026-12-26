import SauberCore
import SwiftUI

/// Sauber's capsule button.
public struct SBButton: View {
    public enum Kind: Sendable { case glass, primary, danger, ghost, accentGhost }
    public enum Size: Sendable { case small, medium, large }

    let title: String
    let kind: Kind
    let size: Size
    let icon: Icon?
    let trailing: Icon?
    let expands: Bool
    let action: () -> Void

    public init(
        _ title: String, kind: Kind = .glass, size: Size = .medium, icon: Icon? = nil, trailing: Icon? = nil,
        expands: Bool = false, action: @escaping () -> Void
    ) {
        self.title = title
        self.kind = kind
        self.size = size
        self.icon = icon
        self.trailing = trailing
        self.expands = expands
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { SBIcon(icon, size: size == .large ? 16 : 15) }
                if !title.isEmpty { Text(title).lineLimit(1) }
                if let trailing { SBIcon(trailing, size: 14) }
            }
            .frame(maxWidth: expands ? .infinity : nil)
        }
        .buttonStyle(SBButtonStyle(kind: kind, size: size, padding: expands ? 8 : nil))
        .fixedSize(horizontal: !expands, vertical: true)
        .agentPlace(.button, title)
    }
}

public struct SBButtonStyle: ButtonStyle {
    @Environment(\.theme) private var t
    @Environment(\.isEnabled) private var enabled
    let kind: SBButton.Kind
    let size: SBButton.Size
    /// Space beside the label, when it differs from the size's own.
    let padding: CGFloat?

    public init(kind: SBButton.Kind = .glass, size: SBButton.Size = .medium, padding: CGFloat? = nil) {
        self.kind = kind
        self.size = size
        self.padding = padding
    }

    public func makeBody(configuration: Configuration) -> some View {
        let (h, px, fs, fw): (CGFloat, CGFloat, CGFloat, Font.Weight) = switch size {
        case .small: (26, 11, 12, .medium)
        case .medium: (30, 14, 12.5, .medium)
        case .large: (40, 22, 14, .semibold)
        }
        let (bg, fg, border): (Color, Color, Color) = switch kind {
        case .glass: (t.glass, t.ink, t.glassLine)
        case .primary: (t.accent, t.accentInk, .clear)
        case .danger: (t.redSoft, t.red, t.redSoft)
        case .ghost: (.clear, t.ink2, .clear)
        case .accentGhost: (t.accentSoft, t.accentText, .clear)
        }
        configuration.label
            .font(.sb(fs, kind == .primary ? .semibold : fw))
            .foregroundStyle(fg)
            .padding(.horizontal, padding ?? px)
            .frame(height: h)
            .background(bg, in: Capsule(style: .circular))
            .overlay(Capsule(style: .circular).strokeBorder(border, lineWidth: 1))
            .contentShape(Capsule(style: .circular))
            .brightness(configuration.isPressed ? (t.isDark ? 0.08 : -0.05) : 0)
            .opacity(enabled ? 1 : 0.45)
    }
}

/// A round button that shows only an icon.
public struct SBIconButton: View {
    @Environment(\.theme) private var t
    let icon: Icon
    let label: String
    let size: CGFloat
    let action: () -> Void

    public init(_ icon: Icon, label: String, size: CGFloat = 30, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            SBIcon(icon, size: 16)
                .foregroundStyle(t.ink2)
                .frame(width: size, height: size)
                .background(t.glass, in: Circle())
                .overlay(Circle().strokeBorder(t.glassLine, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
        .agentPlace(.button, label)
    }
}

/// A quiet "Review ›" link at the end of a row.
public struct SBRowLink: View {
    @Environment(\.theme) private var t
    let title: String
    let action: () -> Void

    public init(_ title: String = L("Review"), action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 1) {
                Text(title)
                SBIcon(.chevron, size: 14)
            }
            .font(.sb(12.5, .medium))
            .foregroundStyle(t.ink2)
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 30)
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .agentPlace(.button, title)
    }
}
