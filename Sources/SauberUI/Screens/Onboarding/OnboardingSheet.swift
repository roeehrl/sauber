import SauberCore
import SwiftUI

/// The first-run sheet that explains Full Disk Access. Drawn over the main window, which
/// it dims. It closes by itself once macOS lets Sauber into the guarded folders.
public struct OnboardingSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    /// The dimming over the main window. One value for both appearances: it only darkens.
    private static let scrim = Color.hex(0x060708, 0.66)
    /// A line of text with a set height sits a little high in its line. These bring the
    /// headline and the paragraph down to where the design has them.
    private static let titleDrop: CGFloat = 1.5
    private static let textDrop: CGFloat = 1.75

    public var body: some View {
        ZStack {
            Rectangle().fill(Self.scrim)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
            sheet
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: app.access.fullDiskAccess) { _, state in
            if state == .granted { app.finishFirstRun() }
        }
        .task {
            // The user grants access in System Settings while this sheet is up. Looking
            // every two seconds lets the sheet close as soon as macOS lets Sauber in.
            guard !app.context.isDemo else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                app.access.probe()
            }
        }
    }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            AppMark(size: 60)
            VStack(alignment: .leading, spacing: 8) {
                Text("Let Sauber see the whole disk")
                    .font(.sb(23, .semibold)).kerning(-0.46)
                    .lineHeight(.exact(points: 31))
                    .offset(y: Self.titleDrop)
                    .accessibilityAddTraits(.isHeader)
                Text("macOS keeps every app out of Mail, Messages, Safari and other apps\u{2019} data until you allow it. Without that, a scan misses most caches and cannot say what is filling your disk.")
                    .font(.sb(13.5)).foregroundStyle(t.ink2)
                    .lineHeight(.exact(points: 20.25))
                    .fixedSize(horizontal: false, vertical: true)
                    .offset(y: Self.textDrop)
            }
            steps
            promises
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // The sheet answers the keyboard as a dialog does: Esc goes on without the
                // permission, Return opens System Settings.
                SBButton("Scan Without It", kind: .ghost, size: .large) {
                    app.finishFirstRun()
                }
                .keyboardShortcut(.cancelAction)
                SBButton("Open Privacy & Security", kind: .primary, size: .large) {
                    if app.context.isDemo {
                        // The demo has no System Settings to open: go on as if access was given.
                        app.finishFirstRun()
                    } else {
                        app.access.open(.privacyAndSecurity)
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(.init(top: 31, leading: 31, bottom: 25, trailing: 31))
        .frame(width: 540)
        // The shadow belongs to the sheet's shape alone. On the whole sheet, every text and
        // tile in it would cast one too and darken what lies below it.
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(t.panel)
                .shadow(color: .black.opacity(0.6), radius: 45, y: 40)
        }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(t.line2, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Full Disk Access")
        .accessibilityAddTraits(.isModal)
    }

    /// What the user does in System Settings on macOS 27, in order.
    private var steps: some View {
        VStack(alignment: .leading, spacing: 2) {
            step(1, "Open Privacy & Security and choose Full Disk Access.")
            step(2, "Click +, pick Sauber, and confirm the warnings macOS shows.")
            step(3, "Quit and reopen Sauber. The first scan starts on its own.")
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(t.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(t.line, lineWidth: 1))
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(.sb(12, .semibold)).tabular()
                .frame(width: 22, height: 22)
                .background(t.glassOn, in: Circle())
                .accessibilityHidden(true)
            Text(text).font(.sb(13)).lineLimit(2)
        }
        .frame(minHeight: 34)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number). \(text)")
    }

    /// What Sauber promises before it is given the whole disk.
    private var promises: some View {
        VStack(alignment: .leading, spacing: 7) {
            promise("Scanning only reads. Nothing is deleted until you choose Clean.")
            promise("Your own files go to the Trash, so you can put them back.")
            // The line is broken where the design breaks it.
            promise("Nothing about your files leaves this Mac. There is no account and no\nanalytics.")
        }
        .padding(.horizontal, 4)
    }

    private func promise(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            SBIcon(.check, size: 14, weight: .semibold)
                .foregroundStyle(t.accentText)
                .padding(.top, 2)
            Text(text)
                .font(.sb(12.5)).foregroundStyle(t.ink2)
                .lineHeight(.exact(points: 18))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Sauber's app icon: a graphite tile with a 5 × 5 grid, one diagonal wiped clean in mint.
/// The icon keeps its own colours in both appearances, so they are fixed here and not
/// taken from the theme.
private struct AppMark: View {
    let size: CGFloat

    private static let top = Color.hex(0x2B3036)
    private static let bottom = Color.hex(0x131517)
    private static let edge = Color.white.opacity(0.12)
    private static let kept = Color.hex(0x56606A)
    private static let cleared = Color.hex(0x3EDDB8)
    private static let empty = Color.white.opacity(0.10)

    var body: some View {
        Canvas { ctx, canvas in
            let s = canvas.width
            let count = 5
            let frame = CGRect(origin: .zero, size: canvas)
            let corner = s * 0.225
            ctx.fill(
                Path(roundedRect: frame, cornerRadius: corner),
                with: .linearGradient(
                    Gradient(colors: [Self.top, Self.bottom]),
                    startPoint: CGPoint(x: s / 2, y: 0), endPoint: CGPoint(x: s / 2, y: s)))
            ctx.stroke(
                Path(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), cornerRadius: corner - 0.5),
                with: .color(Self.edge), lineWidth: 1)

            let pad = s * 0.175
            let gap = s * 0.034
            let tile = (s - 2 * pad - CGFloat(count - 1) * gap) / CGFloat(count)
            for row in 0..<count {
                for column in 0..<count {
                    let diagonal = row + column
                    let fill = diagonal < count - 1 ? Self.kept : diagonal == count - 1 ? Self.cleared : Self.empty
                    let rect = CGRect(
                        x: pad + CGFloat(column) * (tile + gap), y: pad + CGFloat(row) * (tile + gap),
                        width: tile, height: tile)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: tile * 0.26), with: .color(fill))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Sauber app icon")
    }
}
