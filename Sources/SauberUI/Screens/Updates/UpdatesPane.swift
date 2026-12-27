import SauberCore
import SwiftUI

/// Settings, Updates: the installed version, a waiting release with what is new in it, the
/// four checks an install makes, and the daily-check switch.
public struct UpdatesPane: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    public init() {}

    public var body: some View {
        // Everything fits the Settings window. With an error line
        // and the token row on top of that it may not: then the pane scrolls.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollIndicators(.automatic)
        }
        .task { app.updates.syncSettings() }
    }

    private var content: some View {
        let m = app.updates
        return VStack(alignment: .leading, spacing: 18) {
            Panel(padding: 1) {
                VStack(spacing: 0) {
                    UpdateHead()
                    if m.isInstalling {
                        UpdateProgressLine(progress: m.progress, version: m.release?.version ?? "")
                    }
                    if let release = m.shownRelease {
                        if !m.isInstalling { Hairline() }
                        UpdateNotes(release: release)
                    }
                    if let problem = m.problem {
                        Hairline()
                        UpdateMessage(icon: .warn, tint: t.red, text: problem)
                    }
                    if let blocker = m.blocker {
                        Hairline()
                        UpdateMessage(icon: .info, tint: t.ink3, text: blocker.description)
                    }
                }
            }
            if m.needsToken { UpdateTokenGroup() }
            UpdateChecksGroup()
            UpdateDailyCheckGroup()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension UpdateModel {
    var isInstalling: Bool { activity == .installing || activity == .installed }

    /// The release whose notes the pane shows: a newer one, or the one that is installed.
    var shownRelease: Release? {
        guard let release else { return nil }
        return isNewer || release.version == currentVersion ? release : nil
    }
}

// MARK: - The head: icon, version, what to do

private struct UpdateHead: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        let m = app.updates
        let face = Face(m, busy: app.busyWork)
        HStack(spacing: 14) {
            AppMark(size: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(face.title).font(.sb(15, .semibold)).kerning(-0.15).lineLimit(1)
                    .frame(minHeight: 20)
                    .accessibilityAddTraits(.isHeader)
                Text(face.detail).font(.sb(12.5)).foregroundStyle(t.ink2).lineLimit(2)
                    .frame(minHeight: 17)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            HStack(spacing: 8) { actions(m) }
        }
        .padding(14)
        .frame(minHeight: 72)
    }

    @ViewBuilder
    private func actions(_ m: UpdateModel) -> some View {
        switch m.activity {
        case .installing:
            Text("\(m.passedChecks) of \(UpdateCheckStep.allCases.count) checks passed")
                .font(.sb(12.5)).foregroundStyle(t.ink2).tabular().lineLimit(1).fixedSize()
        case .installed:
            if m.problem != nil {
                SBButton(L("Quit Sauber"), kind: .primary) { m.quit() }
            } else if m.waitsToReopen {
                SBButton(L("Reopen now"), kind: .primary) { m.reopenNow() }
            } else {
                Text("Reopening").font(.sb(12.5)).foregroundStyle(t.ink2).lineLimit(1).fixedSize()
            }
        case .waiting:
            SBButton(L("Cancel"), kind: .ghost) { m.cancelWaiting() }
            SBButton(L("Install now"), kind: .primary) { m.installNow() }
        case .idle, .checking:
            SBButton(L("Check Now")) { Task { await m.checkNow() } }
                .disabled(m.activity == .checking)
            if m.isNewer {
                if m.blocker == nil {
                    SBButton(L("Install and Restart"), kind: .primary) { m.install() }
                        .disabled(m.activity == .checking)
                } else {
                    SBButton(L("Release Page"), trailing: .reveal) { m.openReleasePage() }
                }
            }
        }
    }

    /// The two lines beside the icon, for each thing the pane can be showing.
    private struct Face {
        let title: String
        let detail: String

        init(_ m: UpdateModel, busy: AppModel.BusyWork?) {
            // What it waits for is part of the sentence, so each is a text of its own.
            let reopens = switch busy {
            case .clean: L("Reopens when the clean finishes")
            case .other: L("Reopens when Sauber has finished what it is doing")
            case .scan, nil: L("Reopens when the scan finishes")
            }
            let installs = switch busy {
            case .clean: L("Installs when the clean finishes")
            case .other: L("Installs when Sauber has finished what it is doing")
            case .scan, nil: L("Installs when the scan finishes")
            }
            let newest = m.release?.version ?? ""
            switch m.activity {
            case .installing:
                title = L("Installing Sauber \(newest)")
                detail = L("Sauber reopens by itself when this is done.")
            case .installed:
                title = L("Sauber \(newest) is installed")
                if m.problem != nil {
                    detail = L("Quit and reopen Sauber to use it.")
                } else if m.waitsToReopen {
                    detail = reopens
                } else {
                    detail = L("Sauber reopens by itself in a moment.")
                }
            case .waiting:
                title = "Sauber \(m.currentVersion)"
                detail = installs
            case .checking:
                title = "Sauber \(m.currentVersion)"
                detail = L("Looking for the newest version.")
            case .idle:
                title = "Sauber \(m.currentVersion)"
                if m.isNewer {
                    detail = L("Sauber \(newest) is available.")
                } else if let done = m.justUpdated {
                    detail = UpdateWording.updated(done)
                } else if m.status != nil {
                    detail = L("This is the newest version.")
                } else {
                    detail = L("Not checked for a newer version yet.")
                }
            }
        }
    }
}

/// The thin line under the head that fills as an install goes on.
private struct UpdateProgressLine: View {
    @Environment(\.theme) private var t
    let progress: Double
    let version: String

    var body: some View {
        let fraction = min(max(progress, 0), 1)
        GeometryReader { geo in
            UnevenRoundedRectangle(bottomTrailingRadius: 2, topTrailingRadius: 2)
                .fill(t.mark)
                .frame(width: geo.size.width * fraction)
        }
        .frame(height: 3)
        .background(t.free)
        .accessibilityElement()
        .accessibilityLabel("Installing Sauber \(version)")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

// MARK: - What is new

private struct UpdateNotes: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let release: Release

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Eyebrow(L("What\u{2019}s new in \(release.version)"))
                Spacer(minLength: 8)
                Text(UpdateWording.released(release, units: app.units))
                    .font(.sb(12)).foregroundStyle(t.ink3).tabular().lineLimit(1)
            }
            .frame(minHeight: 16.2)
            let lines = Array(release.noteLines.prefix(6))
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle().fill(t.mark).frame(width: 5, height: 5).offset(y: -2)
                                .accessibilityHidden(true)
                            Text(line).font(.sb(12.5)).lineSpacing(2.5).foregroundStyle(t.ink2)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minHeight: 18.2)
                        }
                    }
                }
            }
            SBButton(L("Full release notes"), kind: .ghost, size: .small, trailing: .reveal) {
                app.updates.openReleasePage()
            }
            .padding(.leading, -11)
            .help(app.updates.releasePage.absoluteString)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.init(top: 12, leading: 14, bottom: 10, trailing: 14))
    }
}

/// A line that says what went wrong, or why this copy cannot install updates.
private struct UpdateMessage: View {
    @Environment(\.theme) private var t
    let icon: Icon
    let tint: Color
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            SBIcon(icon, size: 15).foregroundStyle(tint)
            Text(text).font(.sb(12)).lineSpacing(2).foregroundStyle(t.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Groups

/// A titled group of rows, as the Settings window lays them out: a small heading with a
/// note on its right, a panel of rows, and a line under it.
private struct UpdateGroup<Rows: View>: View {
    @Environment(\.theme) private var t
    let title: String
    var trailing = ""
    var foot = ""
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.sb(12, .semibold)).foregroundStyle(t.ink3).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(trailing).font(.sb(12)).foregroundStyle(t.ink3).tabular().lineLimit(1)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 16.2)
            Panel(padding: 1) {
                VStack(spacing: 0) { rows }
            }
            if !foot.isEmpty {
                Text(foot).font(.sb(12)).foregroundStyle(t.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .frame(minHeight: 16.2)
            }
        }
    }
}

// MARK: - The four checks

private struct UpdateChecksGroup: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        let m = app.updates
        let done = m.justUpdated != nil && !m.isInstalling
        UpdateGroup(title: title(m, done: done), trailing: trailing(m, done: done), foot: foot(m, done: done)) {
            row(.releaseSignature, .key, L("Signed with the key built into this copy"), first: true)
            row(.checksum, .doc, L("The download matches the signed file list"))
            row(.developer, .hammer, done ? L("Same developer as the copy it replaced") : L("Same developer as the copy you run now"))
            row(.notarization, .shieldCheck, L("Accepted by macOS as checked by Apple"))
        }
    }

    private func title(_ m: UpdateModel, done: Bool) -> String {
        if m.activity == .installed { return L("Checked before it was installed") }
        if m.isInstalling { return L("Checking the download") }
        return done ? L("Checked before it was installed") : L("Checked before it installs")
    }

    private func trailing(_ m: UpdateModel, done: Bool) -> String {
        if m.isInstalling {
            return m.downloadedBytes > 0 ? L("\(Fmt.size(m.downloadedBytes, app.units)) downloaded") : ""
        }
        guard done, let update = m.justUpdated else { return "" }
        return UpdateWording.capitalised(UpdateWording.when(update.date))
    }

    private func foot(_ m: UpdateModel, done: Bool) -> String {
        // The new version is in place already: nothing left to promise.
        if m.activity == .installed { return "" }
        guard done else { return L("If a check fails, nothing is installed and this version keeps running.") }
        if let note = m.afterUpdateNote { return note }
        let access = app.access.fullDiskAccess == .granted
        switch (access, m.helperCarriedOver) {
        case (_, false?): return L("The helper tool could not be started again. Install it once more in Settings, General.")
        case (true, true?): return L("Full Disk Access and the helper tool carried over to this version.")
        case (true, nil): return L("Full Disk Access carried over to this version.")
        case (false, true?): return L("The helper tool carried over to this version.")
        case (false, nil): return ""
        }
    }

    private func row(_ step: UpdateCheckStep, _ icon: Icon, _ text: String, first: Bool = false) -> some View {
        let state = app.updates.state(of: step)
        var failure: String?
        if case .failed(let why) = state { failure = why }
        return VStack(spacing: 0) {
            if !first { Hairline() }
            HStack(spacing: 10) {
                // The key lies on its side, with the bow at the bottom left.
                SBIcon(icon, size: 16).foregroundStyle(t.ink3)
                    .rotationEffect(.degrees(icon == .key ? -135 : 0))
                Text(UpdateCLI.name(step)).font(.sb(13, .medium)).lineLimit(1)
                    .frame(width: 124, alignment: .leading)
                Text(failure ?? text).font(.sb(12)).foregroundStyle(failure == nil ? t.ink3 : t.red)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(failure ?? "")
                UpdateCheckMark(state: state)
            }
            .padding(.horizontal, 14)
            .frame(height: first ? 38 : 37)
            .accessibilityElement(children: .combine)
        }
    }
}

/// How one check stands: nothing yet, a spinner, "Passed" or "Failed".
private struct UpdateCheckMark: View {
    @Environment(\.theme) private var t
    let state: UpdateCheckState

    var body: some View {
        switch state {
        case .waiting:
            EmptyView()
        case .running:
            HStack(spacing: 6) {
                Spinner(size: 14)
                Text("Checking").font(.sb(12)).foregroundStyle(t.ink2)
            }
            .lineLimit(1).fixedSize()
        case .passed:
            HStack(spacing: 5) {
                SBIcon(.check, size: 13, weight: .bold)
                Text("Passed").font(.sb(12, .medium))
            }
            .foregroundStyle(t.accentText).lineLimit(1).fixedSize()
        case .failed:
            HStack(spacing: 5) {
                SBIcon(.warn, size: 13, weight: .bold)
                Text("Failed").font(.sb(12, .medium))
            }
            .foregroundStyle(t.red).lineLimit(1).fixedSize()
        }
    }
}

// MARK: - The daily check

private struct UpdateDailyCheckGroup: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t

    var body: some View {
        let m = app.updates
        let title = L("Check once a day for new versions")
        UpdateGroup(title: L("Checking for new versions"), trailing: UpdateWording.lastChecked(m.lastChecked)) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.sb(13, .medium)).lineLimit(1).frame(minHeight: 17)
                    Text("Only the list of versions is fetched; nothing about you is sent.")
                        .font(.sb(12)).foregroundStyle(t.ink3).lineLimit(2).frame(minHeight: 17)
                }
                Spacer(minLength: 0)
                SBSwitch(Binding(get: { m.dailyCheck == .on }, set: { m.setDailyCheck($0) }), label: title)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
        }
    }
}

// MARK: - The GitHub token

/// Shown when GitHub answers that the releases cannot be seen without signing in: a place
/// to paste a read-only token, which goes into the Keychain.
private struct UpdateTokenGroup: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    @State private var token = ""
    @State private var saving = false

    var body: some View {
        UpdateGroup(title: L("GitHub access")) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("GitHub token").font(.sb(13, .medium)).lineLimit(1).frame(minHeight: 17)
                    Text("Read-only is enough. Kept in your Keychain.")
                        .font(.sb(12)).foregroundStyle(t.ink3).lineLimit(2).frame(minHeight: 17)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                HStack(spacing: 7) {
                    SBIcon(.key, size: 15).foregroundStyle(t.ink3)
                    SecureField("", text: $token, prompt: Text("Paste the token").foregroundStyle(t.ink3))
                        .textFieldStyle(.plain)
                        .font(.sb(12.5))
                        .foregroundStyle(t.ink)
                        .accessibilityLabel("GitHub token")
                        .onSubmit(save)
                }
                .padding(.horizontal, 11)
                .frame(width: 190, height: 30)
                .background(t.glass, in: Capsule(style: .circular))
                .overlay(Capsule(style: .circular).strokeBorder(t.glassLine, lineWidth: 1))
                SBButton(L("Save"), kind: .glass, action: save)
                    .disabled(saving || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
        }
    }

    private func save() {
        let text = token
        guard !saving, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        saving = true
        Task {
            await app.updates.saveToken(text)
            saving = false
            if !app.updates.needsToken { token = "" }
        }
    }
}

// MARK: - The app's mark
