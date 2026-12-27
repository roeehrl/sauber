import AppKit
import SauberCore
import SwiftUI

/// What the panel beside System Settings shows: one thing to do at a time.
struct AccessGuideCard: View {
    @Environment(\.theme) private var t
    let guide: AccessGuideController

    static let width: CGFloat = 304

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            switch guide.step {
            case .turnOn: turnOn
            case .reopen: reopen
            case .done: done
            }
        }
        .padding(16)
        .frame(width: Self.width, alignment: .leading)
        .background(t.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(t.line2, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Full Disk Access"))
    }

    private var header: some View {
        HStack(spacing: 9) {
            AppMark(size: 22)
            Text(L("Full Disk Access")).font(.sb(12.5, .semibold)).foregroundStyle(t.ink2)
            Spacer(minLength: 0)
            Button {
                guide.stop()
            } label: {
                SBIcon(.close, size: 11, weight: .semibold)
                    .foregroundStyle(t.ink2)
                    .frame(width: 22, height: 22)
                    .background(t.glass, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Close"))
        }
    }

    // MARK: - The switch

    private var turnOn: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Turn on the switch next to Sauber."))
                .font(.sb(17, .semibold)).kerning(-0.2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let bundle = guide.appBundle {
                dragTile(bundle)
            }
            if guide.asksWhatToReach {
                note(.info, L("macOS then asks what Sauber may reach. Choose Bypass System Protections, then Turn On Full Disk Access."))
            }
            note(.refresh, L("If macOS asks, choose Quit & Reopen. Sauber then goes on by itself."))
            Text(L("No list of apps? Click Full Disk Access first."))
                .font(.sb(11.5)).foregroundStyle(t.ink3)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(minLength: 0)
                SBButton(L("I Turned It On"), size: .small) { guide.saysItIsOn() }
            }
        }
    }

    /// Sauber's icon, to drag into the list when Sauber is not in it yet.
    private func dragTile(_ bundle: URL) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: bundle.path))
                .resizable().interpolation(.high)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
            Text(L("Sauber is not in the list? Drag this icon into it."))
                .font(.sb(12.5)).foregroundStyle(t.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(t.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(t.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onDrag { NSItemProvider(object: bundle as NSURL) }
        .help(L("Drag into the Full Disk Access list"))
        .accessibilityElement(children: .combine)
    }

    private func note(_ icon: Icon, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            SBIcon(icon, size: 12, weight: .semibold)
                .foregroundStyle(t.accentText)
                .padding(.top, 2)
            Text(text)
                .font(.sb(12)).foregroundStyle(t.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Reopen

    private var reopen: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Reopen Sauber to finish."))
                .font(.sb(17, .semibold)).kerning(-0.2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(guide.cannotReopen
                ? L("Quit Sauber and open it again. macOS lets an app in only after that.")
                : L("macOS lets an app in only after it is opened again. Sauber picks up where it stopped."))
                .font(.sb(12.5)).foregroundStyle(t.ink2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                SBButton(L("Back"), kind: .ghost, size: .small) { guide.back() }
                if !guide.cannotReopen {
                    SBButton(L("Reopen Sauber"), kind: .primary, size: .small) { guide.reopen() }
                }
            }
        }
    }

    // MARK: - Done

    private var done: some View {
        HStack(spacing: 12) {
            SBIcon(.check, size: 16, weight: .bold)
                .foregroundStyle(t.accentInk)
                .frame(width: 34, height: 34)
                .background(t.accent, in: Circle())
                .accessibilityHidden(true)
            Text(L("Sauber can see the whole disk now."))
                .font(.sb(15, .semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
