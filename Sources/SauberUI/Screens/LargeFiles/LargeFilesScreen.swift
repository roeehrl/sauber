import AppKit
import QuickLook
import SauberCore
import SwiftUI

/// Large & Old Files: big files that have not been opened for a long time, in a table with
/// filters, and an inspector that says what Sauber knows about the selected one.
public struct LargeFilesScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    /// The file Quick Look is showing.
    @State private var quickLook: URL?

    public init() {}

    public var body: some View {
        let model = app.largeFiles
        @Bindable var filters = model
        ScreenScaffold(SectionID.largeFiles.title, tools: {
            SBSearchField($filters.query, placeholder: L("Search files"))
            SBButton(L("Rescan"), icon: .refresh) { Task { await model.scan() } }
                .disabled(model.phase.isScanning || model.isCleaning)
        }) {
            SummaryLine(model.summaryFigure, model.summaryText)
            HStack(alignment: .top, spacing: 14) {
                Panel { list(model) }
                inspector(model)
            }
            .frame(maxHeight: .infinity)
            FooterBar(model.footerNote) {
                PutBackButton()
                SBButton(model.trashTitle, kind: .primary, size: .large, icon: .trash) {
                    Task { await model.moveSelectedToTrash() }
                }
                .disabled(!model.canTrash)
            }
        }
        .quickLookPreview($quickLook)
        .onAppear { model.applySampleTicks() }
    }

    // MARK: - The list

    @ViewBuilder
    private func list(_ model: LargeFilesModel) -> some View {
        if model.report == nil {
            if model.phase.isScanning {
                SectionMessage(L("Looking for large files"), scanningText(model), icon: .archive, busy: true)
            } else {
                SectionMessage(
                    L("Not scanned yet"), L("A scan lists big files you have not opened in a long time. It only reads."),
                    icon: .archive
                ) {
                    SBButton(L("Scan"), icon: .search) { Task { await model.scan() } }
                }
            }
        } else if model.files.isEmpty {
            VStack(spacing: 0) {
                SectionMessage(L("Nothing to list"), model.summaryText, icon: .check)
                UnreadableNote(folders: model.report?.unreadable ?? [])
            }
        } else {
            VStack(spacing: 0) {
                filterBar(model)
                table(model)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                UnreadableNote(folders: model.report?.unreadable ?? [])
            }
        }
    }

    private func scanningText(_ model: LargeFilesModel) -> String {
        if case .scanning(let what) = model.phase, !what.isEmpty { return what }
        return L("Sauber only reads during a scan.")
    }

    private func filterBar(_ model: LargeFilesModel) -> some View {
        @Bindable var filters = model
        return HStack(spacing: 8) {
            SBMenuButton(model.sizeOptions, selection: $filters.sizeFloor, label: L("Smallest size"))
            SBMenuButton(model.ageOptions, selection: $filters.ageFloorDays, label: L("Time since last opened"))
            SBMenuButton(model.kindOptions, selection: $filters.kindFilter, label: L("Kind of file"))
            Spacer(minLength: 0)
            if model.phase.isScanning { Spinner(size: 14) }
            Text(model.countLine).font(.sb(12)).foregroundStyle(t.ink3).tabular().lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
    }

    @ViewBuilder
    private func table(_ model: LargeFilesModel) -> some View {
        let rows = model.visibleFiles
        let focused = model.focusedFile?.id
        if rows.isEmpty {
            SectionMessage(L("No file matches"), L("Loosen the filters or clear the search to see the rest."), icon: .filter)
        } else {
            SBTable(
                columns: [
                    SBColumn("", width: 0.06) { (file: LargeFile) in
                        SBCheckbox(CheckState(model.isSelected(file)), label: L("Select \(file.name)")) { model.toggle(file) }
                    },
                    SBColumn(L("Name"), width: 0.44) { file in TwoLine(file.name, file.folder, places: [file.url]) },
                    SBColumn(L("Kind"), width: 0.17) { file in Num(file.kindTitle).minimumScaleFactor(0.75) },
                    // In the smallest window a date is a few points wider than its column, and may
                    // use the free space beside the size.
                    SBColumn(L("Last opened"), width: 0.18) { file in Num(FileDate.day(file.lastOpened)).fixedSize() },
                    SBColumn(L("Size"), width: 0.15, alignment: .trailing) { file in
                        Num(app.size(file.bytes), strong: file.id == focused)
                    },
                ],
                rows: rows, rowHeight: 46, selection: focused, places: { [$0.url] },
                onSelect: { model.focusedID = $0.id })
        }
    }

    // MARK: - The inspector

    private func inspector(_ model: LargeFilesModel) -> some View {
        let file = model.focusedFile
        let live = !model.context.isDemo
        return Inspector {
            if let file {
                FilePreviewWell(kind: file.kind, caption: file.kindTitle, url: live ? file.url : nil)
                VStack(alignment: .leading, spacing: 4) {
                    Text(file.name).font(.sb(14, .semibold)).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    PathText(file.folder, places: [file.url]).font(.sbMono(11)).foregroundStyle(t.ink3).lineLimit(2).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                FactList(facts(file))
                Hairline()
                NoteBlock(L("Sauber's read"), file.read)
            } else {
                FilePreviewWell(kind: .other, caption: L("No file selected"), url: nil)
                Text("Select a file to see what Sauber knows about it.")
                    .font(.sb(12.5)).foregroundStyle(t.ink3).fixedSize(horizontal: false, vertical: true)
            }
        } actions: {
            FitButton(L("Quick Look"), icon: .eye) {
                if live, let file { quickLook = file.url }
            }
            .disabled(file == nil)
            FitButton(L("Reveal"), icon: .reveal) {
                if live, let file { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
            }
            .disabled(file == nil)
        }
    }

    private func facts(_ file: LargeFile) -> [(String, String)] {
        var pairs = [
            (L("Size"), app.size(file.bytes)),
            (L("Created"), FileDate.day(file.created)),
            (L("Last opened"), FileDate.day(file.lastOpened)),
        ]
        if let from = file.downloadedFrom { pairs.append((L("Downloaded from"), from)) }
        return pairs
    }
}
