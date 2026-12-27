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
            // Up to the window's edge, under the title bar too: the window has no bar of its
            // own, and a strip left undimmed there looks cut off.
            Rectangle().fill(Self.scrim)
                .ignoresSafeArea()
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

    private var isAppStore: Bool { app.edition == .appStore }

    private var sheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            AppMark(size: 60)
            VStack(alignment: .leading, spacing: 8) {
                Text(isAppStore ? L("Let Sauber into your home folder") : L("Let Sauber see the whole disk"))
                    .font(.sb(23, .semibold)).kerning(-0.46)
                    .sbLineHeight(31, size: 23)
                    .offset(y: Self.titleDrop)
                    .accessibilityAddTraits(.isHeader)
                Text(isAppStore
                    ? L("An app from the App Store sees only the folders you choose for it. Sauber needs your home folder: that is where caches, downloads and old files are.")
                    : L("macOS keeps every app out of Mail, Messages, Safari and other apps\u{2019} data until you allow it. Without that, a scan misses most caches and cannot say what is filling your disk."))
                    .font(.sb(13.5)).foregroundStyle(t.ink2)
                    .sbLineHeight(20.25, size: 13.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .offset(y: Self.textDrop)
            }
            steps
            promises
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // The sheet answers the keyboard as a dialog does: Esc goes on without the
                // permission, Return opens System Settings with the guide beside it.
                if !isAppStore {
                    SBButton(L("Scan Without It"), kind: .ghost, size: .large) {
                        app.accessGuide.stop()
                        app.finishFirstRun()
                    }
                    .keyboardShortcut(.cancelAction)
                }
                SBButton(isAppStore ? L("Choose Home Folder…") : L("Allow Full Disk Access"), kind: .primary, size: .large) {
                    if isAppStore {
                        app.access.chooseHomeFolder()
                    } else if app.context.isDemo {
                        // The demo has no System Settings to open: go on as if access was given.
                        app.finishFirstRun()
                    } else {
                        app.accessGuide.start()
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
        .accessibilityLabel(isAppStore ? L("Home folder") : L("Full Disk Access"))
        .accessibilityAddTraits(.isModal)
    }

    /// What the user does, in order. In System Settings the panel beside it says the rest.
    private var steps: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isAppStore {
                step(1, L("Click Choose Home Folder. It opens with your home folder selected."))
                step(2, L("Click Let Sauber In, without choosing another folder."))
                step(3, L("The first scan starts on its own. Sauber asks only once."))
            } else {
                step(1, L("Click Allow Full Disk Access. Sauber stays beside System Settings and shows the one switch."))
                step(2, L("Turn the switch on. The first scan starts on its own."))
            }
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
            promise(L("Scanning only reads. Nothing is deleted until you choose Clean."))
            promise(L("Your own files go to the Trash, so you can put them back."))
            // The line is broken where the design breaks it.
            promise(L("Nothing about your files leaves this Mac. There is no account and no\nanalytics."))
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
                .sbLineHeight(18, size: 12.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
