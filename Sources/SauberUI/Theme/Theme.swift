import SauberCore
import SwiftUI

/// Sauber's colours. Graphite ground, one mint accent, amber for "look at this", coral for
/// destructive actions. State is carried by fill (solid, outlined, slate, dim), not by hue.
public nonisolated struct Theme: Sendable, Equatable {
    public let isDark: Bool
    public let bg, side, sideLine, panel, panel2, well: Color
    public let line, line2: Color
    public let ink, ink2, ink3: Color
    public let accent, accentInk, accentText, mark, accentSoft, accentLine: Color
    public let keep, keep2, keep3, keep4, free: Color
    public let amber, amberSoft, red, redSoft: Color
    public let hover, navActive: Color
    public let glass, glassLine, glassOn: Color
    public let checkOff, checkLine, knob, switchOff: Color

    public static let dark = Theme(
        isDark: true,
        bg: .hex(0x101214), side: .white.opacity(0.045), sideLine: .white.opacity(0.08),
        panel: .hex(0x17191C), panel2: .hex(0x1E2125), well: .hex(0x0B0D0E),
        line: .white.opacity(0.075), line2: .white.opacity(0.14),
        ink: .hex(0xF1F3F4), ink2: .hex(0xB5BCC3), ink3: .hex(0x8D959E),
        accent: .hex(0x3EDDB8), accentInk: .hex(0x05251E), accentText: .hex(0x3EDDB8), mark: .hex(0x3EDDB8),
        accentSoft: .hex(0x3EDDB8, 0.13), accentLine: .hex(0x3EDDB8, 0.55),
        keep: .hex(0x3A4149), keep2: .hex(0x4B535C), keep3: .hex(0x5D6670), keep4: .hex(0x2C3238),
        free: .white.opacity(0.07),
        amber: .hex(0xF0B24C), amberSoft: .hex(0xF0B24C, 0.13), red: .hex(0xFF7A6B), redSoft: .hex(0xFF7A6B, 0.13),
        hover: .white.opacity(0.05), navActive: .white.opacity(0.09),
        glass: .white.opacity(0.07), glassLine: .white.opacity(0.10), glassOn: .white.opacity(0.15),
        checkOff: .white.opacity(0.07), checkLine: .white.opacity(0.22), knob: .white, switchOff: .white.opacity(0.16))

    public static let light = Theme(
        isDark: false,
        bg: .hex(0xF3F4F6), side: .white.opacity(0.72), sideLine: .hex(0x101820, 0.07),
        panel: .white, panel2: .hex(0xF4F6F8), well: .hex(0xE9ECEF),
        line: .hex(0x101820, 0.09), line2: .hex(0x101820, 0.17),
        ink: .hex(0x14181C), ink2: .hex(0x48515B), ink3: .hex(0x616B76),
        accent: .hex(0x0B7F6D), accentInk: .white, accentText: .hex(0x0A7766), mark: .hex(0x17B893),
        accentSoft: .hex(0x17B893, 0.14), accentLine: .hex(0x0B7F6D, 0.55),
        keep: .hex(0x8A949F), keep2: .hex(0xA1AAB3), keep3: .hex(0xB7BEC6), keep4: .hex(0x727C87),
        free: .hex(0x101820, 0.07),
        amber: .hex(0x9A5200), amberSoft: .hex(0xD68A14, 0.15), red: .hex(0xB93227), redSoft: .hex(0xD23C2D, 0.12),
        hover: .hex(0x101820, 0.045), navActive: .hex(0x101820, 0.075),
        glass: .white.opacity(0.85), glassLine: .hex(0x101820, 0.11), glassOn: .hex(0x101820, 0.09),
        checkOff: .white, checkLine: .hex(0x101820, 0.28), knob: .white, switchOff: .hex(0x101820, 0.2))

    /// The colour of a safety state where it fills something (a bar, a block).
    public func fill(_ state: SafetyState) -> Color {
        switch state {
        case .keep: keep2
        case .review: accentLine
        case .safe: mark
        }
    }
}

public nonisolated extension Color {
    static func hex(_ value: UInt32, _ alpha: Double = 1) -> Color {
        Color(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255, opacity: alpha)
    }
}

public extension EnvironmentValues {
    @Entry var theme: Theme = .dark
    /// How sizes are counted, from Settings.
    @Entry var byteUnits: ByteUnits = .decimal
}

/// Puts the theme that matches the appearance into the environment. Wrap every window's
/// root in it.
public struct Themed<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let appearance: SauberSettings.Appearance
    private let content: Content

    public init(appearance: SauberSettings.Appearance = .system, @ViewBuilder content: () -> Content) {
        self.appearance = appearance
        self.content = content()
    }

    public var body: some View {
        let dark: Bool = switch appearance {
        case .system: scheme == .dark
        case .dark: true
        case .light: false
        }
        let theme = dark ? Theme.dark : Theme.light
        content
            .environment(\.theme, theme)
            .foregroundStyle(theme.ink)
            .font(.sb(13))
            .preferredColorScheme(appearance == .system ? nil : (dark ? .dark : .light))
    }
}

public extension Font {
    /// The system font at a size from the design, in points.
    static func sb(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static func sbMono(_ size: CGFloat = 11.5) -> Font {
        .system(size: size, design: .monospaced)
    }
}

public extension View {
    /// Figures that line up in columns.
    func tabular() -> some View { monospacedDigit() }

    /// Lines of text exactly `points` apart, for system text of `size`.
    /// Before macOS 26 there is no exact line height, so the space between
    /// lines is widened by the difference from the font's own line height.
    @ViewBuilder
    func sbLineHeight(_ points: CGFloat, size: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            lineHeight(.exact(points: points))
        } else {
            let own = NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: size))
            lineSpacing(max(0, points - own))
        }
    }
}
