import SauberCore
import SwiftUI

/// "Put Back…" at the foot of a section whose files go to the Trash. Shows only when there is
/// something Sauber can bring back.
struct PutBackButton: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let model = app.putBack
        Group {
            if !model.items.isEmpty {
                SBButton(L("Put Back…"), size: .large, icon: .undo) { model.isShowing = true }
            }
        }
        .task(id: app.busyWork == nil) { await model.refresh() }
        .sheet(isPresented: Binding(get: { model.isShowing }, set: { model.isShowing = $0 })) {
            Themed(appearance: app.settings.value.appearance) { PutBackSheet() }
                .environment(app)
                .environment(\.byteUnits, app.settings.value.units)
        }
    }
}

/// What Sauber moved to the Trash, newest first, with a way back for each.
struct PutBackSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var t
    @State private var chosen: Set<UUID> = []

    var body: some View {
        let model = app.putBack
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Put back").font(.sb(16, .semibold)).accessibilityAddTraits(.isHeader)
                Text("What Sauber moved to the Trash goes back to where it was.").font(.sb(12.5)).foregroundStyle(t.ink2)
            }
            Panel {
                if model.items.isEmpty {
                    Text("There is nothing left to put back.").font(.sb(12.5)).foregroundStyle(t.ink3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    SBTable(
                        columns: [
                            SBColumn("", width: 0.06) { (item: TrashedItem) in
                                SBCheckbox(CheckState(chosen.contains(item.id)), label: L("Put back \(name(item))")) { toggle(item) }
                            },
                            SBColumn(L("Name"), width: 0.58) { item in TwoLine(name(item), folder(item)) },
                            SBColumn(L("Removed"), width: 0.2) { item in Num(Fmt.day(item.date)) },
                            SBColumn(L("Size"), width: 0.16, alignment: .trailing) { item in Num(app.units == .decimal ? Fmt.size(item.bytes) : Fmt.size(item.bytes, .binary)) },
                        ],
                        rows: model.items, onSelect: toggle)
                }
            }
            .frame(maxHeight: .infinity)
            if let problem = model.problem { SettingsProblemLine(text: problem) }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                SBButton(L("Close")) { model.isShowing = false }.keyboardShortcut(.cancelAction)
                SBButton(chosen.isEmpty ? L("Put Back") : L("Put Back \(chosen.count)"), kind: .primary) {
                    Task {
                        await model.putBack(chosen)
                        chosen = []
                    }
                }
                .disabled(chosen.isEmpty || model.isWorking)
            }
        }
        .padding(20)
        .frame(width: 640, height: 460)
        .background(t.bg)
    }

    private func toggle(_ item: TrashedItem) {
        if chosen.remove(item.id) == nil { chosen.insert(item.id) }
    }

    private func name(_ item: TrashedItem) -> String { (item.original as NSString).lastPathComponent }
    private func folder(_ item: TrashedItem) -> String {
        app.context.env.display(URL(fileURLWithPath: item.original).deletingLastPathComponent())
    }
}
