import AppKit
import SauberCore
import SwiftUI

/// The Protection screen: a security check, not an antivirus. On the left what was checked
/// and the privacy traces; on the right the protections of macOS and the optional deep scan.
public struct ProtectionScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    @State private var sheet: ProtectionSheet?
    @State private var confirmsClear = false

    /// The design draws a panel's hairline border around its content, not over it.
    private static let border: CGFloat = 1
    static let footnote = L("Sauber checks when you ask and on a schedule. Blocking in real time stays with macOS, which already does it.")

    public init() {}

    /// Opens with one of its sheets showing, to draw it in a picture.
    init(showing sheet: ProtectionSheet) {
        _sheet = State(initialValue: sheet)
    }

    private var model: ProtectionModel { app.protection }
    private var report: ProtectionReport { model.report ?? ProtectionReport() }
    private var hasReport: Bool { model.report != nil }

    public var body: some View {
        ScreenScaffold(SectionID.protection.title) {
            SummaryLine(report.figure, summaryText)
            ScrollView {
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) {
                        securityCheck
                        privacyTraces
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 14) {
                        systemProtections
                        deepScan
                    }
                    .frame(width: 340)
                }
            }
            .scrollIndicators(.automatic)
            .scrollBounceBehavior(.basedOnSize)
            .bringsAgentRows(report.traces.map(\.id))
            FooterBar(model.notice ?? Self.footnote) { footerButtons }
        }
        .overlay {
            if let sheet { sheetView(sheet) }
        }
        .holdsAgents(sheet != nil)
        .confirmationDialog(clearTitle, isPresented: $confirmsClear) {
            Button("Clear", role: .destructive) { Task { await model.clearSelectedTraces() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(clearMessage)
        }
    }

    // MARK: - Summary and footer

    /// The sentence beside the big words, with what the Startup Items section knows added.
    private var summaryText: String {
        if app.context.isDemo {
            return report.summary(startupItems: app.startup.totals.items, startupNote: L("One unsigned startup script is worth a look."))
        }
        var note: String?
        if app.startup.phase == .ready, let flag = app.startup.attention, flag.tone == .amber || flag.tone == .red {
            note = L("Startup Items is worth a look: \(flag.text).")
        }
        return report.summary(startupItems: app.startup.phase == .ready ? app.startup.totals.items : 0, startupNote: note)
    }

    @ViewBuilder
    private var footerButtons: some View {
        if model.isClearing {
            HStack(spacing: 10) {
                Spinner(size: 16)
                Text("Clearing").font(.sb(14, .semibold))
            }
            .padding(.horizontal, 22)
            .frame(height: 40)
        } else if !model.chosenTraces.isEmpty {
            SBButton(L("Clear \(model.chosenTraces.count) Traces"), kind: .primary, size: .large) {
                confirmsClear = true
            }
        } else if !hasReport, !model.phase.isScanning {
            SBButton(L("Check Now"), kind: .primary, size: .large) { Task { await model.scan() } }
        }
    }

    private var clearTitle: String {
        L("Clear the traces of \(ProtectionFormat.list(model.chosenTraces.map(\.name), limit: 3))?")
    }

    private var clearMessage: String {
        (model.chosenTraces.map(\.whatHappens) + [
            model.clearsToTrash ? L("Settings moves what is cleaned to the Trash, so the traces are gone once you empty it.") : L("This cannot be undone.")
        ]).joined(separator: "\n\n")
    }

    // MARK: - Security check

    private var securityCheck: some View {
        Panel {
            VStack(spacing: 0) {
                ProtectionPanelHead(title: L("Security check"), icon: .shieldCheck, tone: hasReport ? Tone(report.attention?.tone ?? .accent) : .neutral) {
                    checkStatus
                }
                ProtectionCheckRow(
                    title: L("XProtect rules"), detail: report.rules.detail,
                    help: report.rules.version.map { L("Version \($0)") }
                ) {
                    ProtectionVerdict(report.rules.verdict)
                }
                ProtectionCheckRow(title: L("XProtect Remediator"), detail: report.remediator.detail) {
                    ProtectionVerdict(report.remediator.verdict)
                }
                ProtectionCheckRow(
                    title: L("App signatures"), detail: report.signatures.detail,
                    action: report.signatures.failing.isEmpty ? nil : { sheet = .signatures }
                ) {
                    ProtectionVerdict(report.signatures.verdict)
                }
                ProtectionCheckRow(title: L("Startup items"), detail: startup.detail, action: { app.selection = .startup }) {
                    if let verdict = startup.verdict { ProtectionVerdict(verdict) }
                }
            }
            .padding(Self.border)
        }
    }

    /// The right of the panel's head: when the check ran, as a quiet link that runs it again.
    @ViewBuilder
    private var checkStatus: some View {
        if model.phase.isScanning {
            HStack(spacing: 7) {
                Spinner(size: 14)
                ProtectionHeadNote(L("Checking"))
            }
        } else if let checked = report.checkedAt {
            TimelineView(.periodic(from: .now, by: 30)) { _ in
                Button {
                    Task { await model.scan() }
                } label: {
                    ProtectionHeadNote(Fmt.ago(checked)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Check again")
                .accessibilityLabel("Checked \(Fmt.ago(checked)). Check again")
            }
        } else {
            ProtectionHeadNote(L("Not checked yet"))
        }
    }

    /// The Startup Items section's own words. The row links there.
    private var startup: (detail: String, verdict: Attention?) {
        if app.context.isDemo {
            return (L("10 signed. 1 unsigned script was added on 12 Dec"), Attention(L("Look"), tone: .amber))
        }
        switch app.startup.phase {
        case .idle:
            return (L("What runs at login and in the background. Not checked yet"), nil)
        case .scanning:
            return (L("Checking what runs at login and in the background"), nil)
        case .failed(let why):
            return (why, Attention(L("Look"), tone: .amber))
        case .ready:
            let detail = app.startup.headline.isEmpty ? L("What runs at login and in the background") : app.startup.headline
            if let flag = app.startup.attention, flag.tone == .amber || flag.tone == .red {
                return (detail, Attention(L("Look"), tone: flag.tone))
            }
            return (detail, Attention(L("Clear (nothing wrong)"), tone: .accent))
        }
    }

    // MARK: - Privacy traces

    private var privacyTraces: some View {
        let traces = report.traces
        return Panel {
            VStack(spacing: 0) {
                ProtectionPanelHead(title: L("Privacy traces"), icon: .eye) {
                    ProtectionHeadNote(selectionNote)
                }
                if traces.isEmpty {
                    Hairline()
                    Text(hasReport ? L("No browser history, recent items or saved networks were found.") : L("Browser history, recent items and saved Wi-Fi networks. Not checked yet."))
                        .font(.sb(12)).foregroundStyle(t.ink3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                } else {
                    SBTable(columns: traceColumns, rows: traces, rowHeight: 44, scrolls: false, onSelect: { trace in
                        if trace.clearable {
                            model.toggle(trace)
                        } else if trace.settingsURL != nil {
                            model.openSettings(trace.settingsURL)
                        }
                    })
                    .frame(height: 33 + CGFloat(traces.count) * 44)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                }
            }
            .padding(Self.border)
        }
    }

    private var selectionNote: String {
        let chosen = model.chosenTraces
        guard !chosen.isEmpty else { return L("Nothing selected") }
        let bytes = model.chosenBytes
        let selected = L("\(chosen.count) selected")
        return bytes > 0 ? "\(selected) · \(Fmt.size(bytes, app.units))" : selected
    }

    private var traceColumns: [SBColumn<PrivacyTrace>] {
        let model = self.model
        let units = app.units
        return [
            SBColumn("", width: 0.06) { trace in
                if trace.clearable {
                    SBCheckbox(CheckState(model.isSelected(trace)), label: L("Clear \(trace.name)")) { model.toggle(trace) }
                        // The design sets the box a little above the middle of the row.
                        .padding(.bottom, 4)
                } else {
                    // Not something Sauber clears: it opens elsewhere, or it cannot be read.
                    SBIcon(trace.settingsURL != nil ? .reveal : .lock, size: 16)
                        .foregroundStyle(t.ink3)
                        .protectionHelp(trace.blocked)
                        .accessibilityLabel(trace.blocked ?? "")
                }
            },
            SBColumn(L("Trace"), width: 0.50) { trace in
                TwoLine(trace.name, trace.detail, monoDetail: false, spacing: 4, truncation: .tail)
                    .padding(.bottom, 2)
                    .protectionHelp(trace.blocked ?? trace.whatHappens)
            },
            SBColumn(L("Holds"), width: 0.24) { trace in
                ProtectionCount(trace.holds)
            },
            SBColumn(L("Size"), width: 0.20, alignment: .trailing) { trace in
                ProtectionCount(trace.bytes.map { Fmt.size($0, units) } ?? "")
            },
        ]
    }

    // MARK: - macOS protections

    private var systemProtections: some View {
        Panel {
            VStack(spacing: 0) {
                ProtectionPanelHead(title: L("macOS protections"), icon: .lock) {
                    ProtectionHeadNote(hasReport ? L("\(report.protectionsOn) of \(report.protections.count) on") : "")
                }
                ForEach(report.protections) { protection in
                    ProtectionStatRow(
                        icon: stateIcon(protection.state), title: protection.title,
                        chevron: protection.state == .off && protection.settingsURL != nil,
                        help: [protection.explanation, protection.note, L("Read from: \(protection.evidence)")].compactMap { $0 }.joined(separator: "\n"),
                        action: protection.settingsURL == nil ? nil : { model.openSettings(protection.settingsURL) }
                    ) {
                        statePill(protection)
                    }
                }
            }
            .padding(Self.border)
        }
    }

    private func stateIcon(_ state: SystemProtection.State) -> Icon {
        switch state {
        case .on: .check
        case .off: .warn
        case .unknown: .info
        }
    }

    @ViewBuilder
    private func statePill(_ protection: SystemProtection) -> some View {
        switch protection.state {
        case .on: Pill(L("On"), tone: .accent, icon: .check)
        case .off: Pill(L("Off"), tone: .amber)
        case .unknown: Pill(hasReport ? L("Unknown") : L("Not checked"))
        }
    }

    // MARK: - Deep scan

    private var deepScan: some View {
        let status = report.deepScan
        let findings = status.last?.findings ?? []
        let lookups = app.settings.value.virusTotalLookups
        return Panel {
            VStack(spacing: 0) {
                ProtectionPanelHead(title: L("Deep scan"), icon: .search) {
                    ProtectionHeadNote("ClamAV")
                }
                deepScanText(status)
                    .padding(.horizontal, 14)
                    .padding(.top, 1.5)
                    .padding(.bottom, 13.5)
                if hasReport, !status.installed {
                    ProtectionCommandBox(command: DeepScanStatus.installCommand, copied: model.copiedInstallCommand) {
                        model.copyInstallCommand()
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
                if !findings.isEmpty {
                    ProtectionStatRow(icon: .bug, title: L("Findings"), chevron: true, action: { sheet = .findings }) {
                        Pill(ByteFormat.count(findings.count), tone: .red)
                    }
                }
                if hasReport, model.deepActivity == .idle, status.signaturesAreStale(now: app.context.env.now()), !app.context.isDemo {
                    ProtectionStatRow(
                        icon: .download, title: L("Update signatures"), chevron: true,
                        help: L("Runs freshclam, which downloads ClamAV’s current signatures."),
                        action: { Task { await model.updateSignatures() } }
                    ) {
                        ProtectionCount("freshclam")
                    }
                }
                ProtectionStatRow(icon: .folder, title: L("Places to scan"), chevron: true, action: { sheet = .places }) {
                    ProtectionCount(L("\(app.settings.value.deepScanFolders.count) folders"))
                }
                ProtectionStatRow(icon: .globe, title: L("VirusTotal lookups"), chevron: true, action: {
                    sheet = .virusTotal
                    Task { await model.refreshKeyState() }
                }) {
                    Pill(lookups ? L("On") : L("Off"), tone: lookups ? .accent : .neutral)
                }
                Hairline()
                Group {
                    if model.isDeepScanning {
                        SBButton(L("Stop"), icon: .stop, expands: true) { model.stopDeepScan() }
                    } else if hasReport, !status.installed, !app.context.isDemo {
                        SBButton(L("Look for ClamAV Again"), icon: .refresh, expands: true) { Task { await model.refreshDeepScanStatus() } }
                    } else {
                        SBButton(L("Scan Now"), icon: .play, expands: true) { model.startDeepScan() }
                            .disabled(!hasReport || model.deepActivity != .idle || app.settings.value.deepScanFolders.isEmpty)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 14)
            }
            .padding(Self.border)
        }
    }

    /// The paragraph at the top of the panel: what the scan is, or where it is right now.
    @ViewBuilder
    private func deepScanText(_ status: DeepScanStatus) -> some View {
        switch model.deepActivity {
        case .scanning(let started, let progress):
            TimelineView(.periodic(from: started, by: 1)) { context in
                HStack(alignment: .top, spacing: 9) {
                    Spinner(size: 14).padding(.top, 2)
                    paragraph(scanningText(started: started, now: context.date, progress: progress))
                }
            }
        case .updating:
            HStack(alignment: .top, spacing: 9) {
                Spinner(size: 14).padding(.top, 2)
                paragraph(L("Downloading ClamAV’s current signatures with freshclam."))
            }
        case .idle:
            paragraph(hasReport
                ? status.summary
                : L("Reads every file in the places you pick, using ClamAV’s open-source signatures. Optional, and only when you ask."))
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(text).font(.sb(12.5)).lineSpacing(3).foregroundStyle(t.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scanningText(started: Date, now: Date, progress: DeepScanProgress) -> String {
        let seconds = max(Int(now.timeIntervalSince(started)), 0)
        let clock = String(format: "%d:%02d", seconds / 60, seconds % 60)
        var parts = [L("Scanning \(app.settings.value.deepScanFolders.count) places. \(clock) so far")]
        if let files = progress.filesToRead { parts.append(L("\(files) files to read")) }
        parts.append(progress.findings.isEmpty ? L("nothing found yet") : L("\(progress.findings.count) files flagged"))
        return parts.joined(separator: ", ") + "."
    }

    // MARK: - Sheets

    @ViewBuilder
    private func sheetView(_ sheet: ProtectionSheet) -> some View {
        let close = { self.sheet = nil }
        switch sheet {
        case .places: PlacesSheet(close: close)
        case .virusTotal: VirusTotalSheet(close: close)
        case .findings: FindingsSheet(close: close)
        case .signatures: SignaturesSheet(close: close)
        }
    }
}

/// What a row of the Protection screen can open.
enum ProtectionSheet: Identifiable {
    case places, virusTotal, findings, signatures

    var id: Self { self }
}

// MARK: - Places to scan

/// The folders the deep scan reads. The same list is in the settings file.
private struct PlacesSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    let close: () -> Void

    var body: some View {
        let folders = app.settings.value.deepScanFolders
        ProtectionSheetFrame(
            title: L("Places to scan"),
            text: L("The deep scan reads every file in these folders and the folders inside them. More places take longer. Paths under Exclusions in Settings are skipped."),
            close: close
        ) {
            if folders.isEmpty {
                Hairline()
                Text("No places yet. Add a folder to scan.").font(.sb(12.5)).foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .frame(height: 44)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(folders, id: \.self) { folder in
                        Hairline()
                        HStack(spacing: 11) {
                            SBIcon(.folder, size: 16).foregroundStyle(t.ink3)
                            PathText(folder).font(.sbMono(12)).foregroundStyle(t.ink).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            if isMissing(folder) { Pill(L("Not found"), tone: .amber) }
                            SBIconButton(.close, label: L("Remove \(folder)"), size: 26) { remove(folder) }
                        }
                        .padding(.leading, 18)
                        .padding(.trailing, 14)
                        .frame(height: 42)
                    }
                }
            }
            .frame(height: min(CGFloat(folders.count) * 43, 301))
            Hairline()
            HStack {
                SBButton(L("Add Folder…"), icon: .plus) { add() }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 54)
        }
    }

    /// Looks at the disk, so never in the demo.
    private func isMissing(_ folder: String) -> Bool {
        !app.context.isDemo && !FSScan.exists(app.context.env.expand(folder))
    }

    private func remove(_ folder: String) {
        let env = app.context.env
        app.settingsActions.setDeepScanFolders(app.settings.value.deepScanFolders.filter { $0 != folder }.map(env.expand))
    }

    private func add() {
        if app.context.isDemo {
            // The demo only changes the model: it adds a sample folder.
            if !app.settings.value.deepScanFolders.contains("~/Pictures") {
                app.settings.value.deepScanFolders.append("~/Pictures")
            }
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = L("Add")
        panel.message = L("Choose folders for the deep scan to read.")
        guard panel.runModal() == .OK else { return }
        let now = app.settings.value.deepScanFolders.map(app.context.env.expand)
        app.settingsActions.setDeepScanFolders(now + panel.urls)
    }
}

// MARK: - VirusTotal

/// The switch for VirusTotal lookups and the user's API key.
private struct VirusTotalSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    @State private var draft = ""
    let close: () -> Void

    var body: some View {
        @Bindable var settings = app.settings
        let model = app.protection
        ProtectionSheetFrame(
            title: L("VirusTotal lookups"),
            text: L("When the deep scan flags a file, or an app’s signature fails, Sauber can ask VirusTotal what dozens of scanners make of it. Only the file’s SHA-256 hash is sent: the file never leaves this Mac. Lookups use your own API key and stay under the public limit of four a minute."),
            close: close
        ) {
            Hairline()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Look up flagged files").font(.sb(13, .medium))
                    Text("Off unless you turn it on").font(.sb(12)).foregroundStyle(t.ink3)
                }
                Spacer(minLength: 0)
                SBSwitch($settings.value.virusTotalLookups, label: L("Look up flagged files on VirusTotal"))
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            .onChange(of: app.settings.value.virusTotalLookups) { model.virusTotalSettingChanged() }
            Hairline()
            VStack(alignment: .leading, spacing: 9) {
                Text("API key").font(.sb(13, .medium))
                if model.hasVirusTotalKey {
                    HStack(spacing: 10) {
                        Pill(L("Saved in the Keychain"), tone: .accent, icon: .check)
                        Spacer(minLength: 0)
                        SBButton(L("Remove Key"), kind: .danger, size: .small) { Task { await model.removeVirusTotalKey() } }
                            .disabled(model.isChangingKey)
                    }
                } else {
                    HStack(spacing: 8) {
                        SecureField("", text: $draft, prompt: Text("Paste your VirusTotal API key").foregroundStyle(t.ink3))
                            .textFieldStyle(.plain)
                            .font(.sbMono(12))
                            .foregroundStyle(t.ink)
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                            .background(t.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(t.line, lineWidth: 1))
                            .accessibilityLabel("VirusTotal API key")
                            .onSubmit(save)
                        SBButton(L("Save"), action: save)
                            .disabled(model.isChangingKey || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Text("A free key comes with a VirusTotal account. Sauber keeps it in your Keychain, not in its settings file.")
                        .font(.sb(12)).foregroundStyle(t.ink3).fixedSize(horizontal: false, vertical: true)
                }
                if let error = model.keyError {
                    Text(error).font(.sb(12)).foregroundStyle(t.amber).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private func save() {
        let key = draft
        Task {
            if await app.protection.saveVirusTotalKey(key), draft == key { draft = "" }
        }
    }
}

// MARK: - Findings

/// The files the deep scan flagged. Sauber lists them and removes nothing.
private struct FindingsSheet: View {
    @Environment(AppModel.self) private var app
    let close: () -> Void

    var body: some View {
        let model = app.protection
        let findings = model.report?.deepScan.last?.findings ?? []
        ProtectionSheetFrame(
            title: L("\(findings.count) files flagged by the deep scan"),
            text: L("ClamAV matched these files against its signatures. A match can be a false alarm, so Sauber leaves them where they are: reveal a file, look at it, and decide."),
            width: 600, close: close
        ) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(findings) { finding in
                        ProtectionFindingRow(
                            name: (finding.path as NSString).lastPathComponent,
                            problem: L("Matches the signature \(finding.signature)"),
                            path: app.context.env.display(URL(fileURLWithPath: finding.path)),
                            tone: .red, verdict: model.verdicts[finding.path]
                        ) {
                            model.reveal(finding.path)
                        }
                    }
                }
            }
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: findings.count <= 4)
        }
    }
}

// MARK: - Signatures

/// The apps whose signature is missing or does not match.
private struct SignaturesSheet: View {
    @Environment(AppModel.self) private var app
    let close: () -> Void

    var body: some View {
        let model = app.protection
        let failing = model.report?.signatures.failing ?? []
        ProtectionSheetFrame(
            title: L("\(failing.count) apps without a valid signature"),
            text: L("A signature says who made an app and that nothing changed it since. These apps have none that holds. That is common for tools you built yourself and for old apps; for anything else, get a fresh copy from its maker."),
            width: 600, close: close
        ) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(failing) { app in
                        ProtectionFindingRow(
                            name: app.name, problem: app.problem ?? L("The signature is not valid"),
                            path: self.app.context.env.display(URL(fileURLWithPath: app.path)),
                            tone: .amber, verdict: model.verdicts[app.path]
                        ) {
                            model.reveal(app.path)
                        }
                    }
                }
            }
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: failing.count <= 4)
        }
    }
}
