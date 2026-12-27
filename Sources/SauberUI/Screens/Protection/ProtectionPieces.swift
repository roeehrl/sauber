import SauberCore
import SwiftUI

/// The head of a panel on the Protection screen: icon, title, and something on the right
/// that can be more than text (a link to check again, a spinner).
struct ProtectionPanelHead<Trailing: View>: View {
    let title: String
    let icon: Icon
    var tone: Tone = .neutral
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            IconTile(icon, size: 28, tone: tone)
            Text(title).font(.sb(13.5, .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }
}

/// The quiet text on the right of a panel head.
struct ProtectionHeadNote: View {
    @Environment(\.theme) private var t
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.sb(12)).foregroundStyle(t.ink3).tabular().lineLimit(1)
    }
}

/// A row of the "Security check" list: a title over a sentence, a verdict on the right.
/// With an action the whole row is a button and ends in a chevron.
struct ProtectionCheckRow<Control: View>: View {
    @Environment(\.theme) private var t
    let title: String
    let detail: String
    var help: String? = nil
    var action: (() -> Void)? = nil
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            if let action {
                Button(action: action) { row(opens: true) }
                    .buttonStyle(.plain)
                    .hoverRow()
            } else {
                row(opens: false)
            }
        }
        .protectionHelp(help)
    }

    private func row(opens: Bool) -> some View {
        HStack(spacing: 12) {
            // The design's line height (1.35) leaves two points between the lines and
            // sets the pair a point above the middle of the row.
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.sb(13, .medium)).foregroundStyle(t.ink).lineLimit(1)
                Text(detail).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            control
            if opens { SBIcon(.chevron, size: 13).foregroundStyle(t.ink3) }
        }
        .padding(.vertical, 7)
        .padding(.leading, 14)
        .padding(.trailing, opens ? 12 : 14)
        .frame(minHeight: 51)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .agentPlace(.setting, title, value: detail)
    }
}

/// A one-line row of the right-hand panels: an icon, a name, a state. With an action the
/// row is a button; the chevron shows only where the design asks for one.
struct ProtectionStatRow<Right: View>: View {
    @Environment(\.theme) private var t
    let icon: Icon
    let title: String
    var chevron = false
    var help: String? = nil
    var action: (() -> Void)? = nil
    @ViewBuilder let right: Right

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            if let action {
                Button(action: action) { row }
                    .buttonStyle(.plain)
                    .hoverRow()
            } else {
                row
            }
        }
        .protectionHelp(help)
    }

    private var row: some View {
        HStack(spacing: 11) {
            SBIcon(icon, size: 16).foregroundStyle(t.ink3)
            Text(title).font(.sb(13, .medium)).foregroundStyle(t.ink).lineLimit(1)
            Spacer(minLength: 0)
            right
            if chevron { SBIcon(.chevron, size: 13).foregroundStyle(t.ink3) }
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(height: 39)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A small figure in a row: "4 folders", "1,204 sites".
struct ProtectionCount: View {
    @Environment(\.theme) private var t
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.sb(12)).foregroundStyle(t.ink2).tabular().lineLimit(1)
    }
}

/// A verdict as a pill: accent verdicts carry a tick.
struct ProtectionVerdict: View {
    let verdict: Attention

    init(_ verdict: Attention) { self.verdict = verdict }

    var body: some View {
        Pill(verdict.text, tone: Tone(verdict.tone), icon: verdict.tone == .accent ? .check : nil)
    }
}

/// A command in a well, with a button that copies it.
struct ProtectionCommandBox: View {
    @Environment(\.theme) private var t
    let command: String
    let copied: Bool
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(command).font(.sbMono(12)).foregroundStyle(t.ink).lineLimit(1).textSelection(.enabled)
            Spacer(minLength: 0)
            SBButton(copied ? L("Copied") : L("Copy"), size: .small, action: copy)
        }
        .padding(.leading, 11)
        .padding(.trailing, 5)
        .frame(height: 36)
        .background(t.well, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(t.line, lineWidth: 1))
    }
}

/// A panel over the dimmed screen, for the lists and settings that the rows open.
struct ProtectionSheetFrame<Content: View>: View {
    @Environment(\.theme) private var t
    let title: String
    let text: String
    var width: CGFloat = 540
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(t.isDark ? 0.5 : 0.25)
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityHidden(true)
            Panel {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title).font(.sb(15, .semibold)).accessibilityAddTraits(.isHeader)
                        Text(text).font(.sb(12.5)).lineSpacing(2.5).foregroundStyle(t.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 18)
                    .padding(.bottom, 14)
                    content
                    Hairline()
                    HStack {
                        Spacer(minLength: 0)
                        SBButton(L("Done"), kind: .primary, action: close)
                            .keyboardShortcut(.defaultAction)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 54)
                }
                .frame(width: width)
            }
            .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
        }
        .onExitCommand(perform: close)
    }
}

/// One thing in a sheet's list: a name, what is wrong with it, where it is, and Reveal.
struct ProtectionFindingRow: View {
    @Environment(\.theme) private var t
    let name: String
    let problem: String
    let path: String
    let tone: Tone
    let verdict: VirusTotalVerdict?
    let reveal: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(alignment: .top, spacing: 12) {
                IconTile(.warn, size: 28, tone: tone)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.sb(13, .medium)).lineLimit(1).truncationMode(.middle)
                    Text(problem).font(.sb(12)).foregroundStyle(t.ink2).fixedSize(horizontal: false, vertical: true)
                    Text(path).font(.sbMono(11)).foregroundStyle(t.ink3).lineLimit(2).truncationMode(.middle)
                        .textSelection(.enabled)
                    if let verdict {
                        HStack(spacing: 6) {
                            SBIcon(.globe, size: 13).foregroundStyle(Tone(verdict.tone).colors(t).fg)
                            Text(verdict.note).font(.sb(12)).foregroundStyle(Tone(verdict.tone).colors(t).fg)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SBButton(L("Reveal"), size: .small, icon: .reveal, action: reveal)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
        }
    }
}

extension View {
    /// A tooltip, when there is one to show.
    @ViewBuilder
    func protectionHelp(_ text: String?) -> some View {
        if let text, !text.isEmpty { help(text) } else { self }
    }
}
