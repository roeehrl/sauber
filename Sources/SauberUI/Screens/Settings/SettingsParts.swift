import AppKit
import SauberCore
import SwiftUI

// The pieces every Settings pane is built from: a group with a small heading, a row with a
// title, a line of explanation and a control, a list of paths, and the words for choices.

/// A small heading over one panel of rows, with an optional figure on the right and an
/// optional line underneath.
struct SettingsGroup<Content: View>: View {
    @Environment(\.theme) private var t
    let title: String
    var trailing: String = ""
    var note: String = ""
    /// A line under the panel that reports something that went wrong.
    var problem: String = ""
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).font(.sb(12, .semibold)).foregroundStyle(t.ink3)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !trailing.isEmpty {
                    Text(trailing).font(.sb(12)).foregroundStyle(t.ink3).tabular()
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 4)
            .frame(height: 16)
            // The panel's hairline border is drawn inside it, so the rows start one point in.
            Panel {
                VStack(spacing: 0) { content }.padding(1)
            }
            if !note.isEmpty {
                Text(note).font(.sb(12)).foregroundStyle(t.ink3)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !problem.isEmpty {
                SettingsProblemLine(text: problem)
            }
        }
    }
}

/// One setting: its name, a line that explains it, and its control on the right.
struct SettingsRow<Control: View>: View {
    @Environment(\.theme) private var t
    var first = false
    let title: String
    var detail: String = ""
    /// The setting does nothing right now (what it belongs to is switched off).
    var dimmed = false
    @ViewBuilder let control: Control

    var body: some View {
        VStack(spacing: 0) {
            if !first { Hairline() }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.sb(13, .medium)).lineLimit(1)
                    if !detail.isEmpty {
                        Text(detail).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: first ? 52 : 51)
            .opacity(dimmed ? 0.45 : 1)
            .disabled(dimmed)
        }
        .accessibilityElement(children: .contain)
        .agentPlace(.setting, title, value: dimmed ? "off" : nil)
    }
}

/// A line that says something went wrong, with an optional button to try again.
struct SettingsProblemLine: View {
    @Environment(\.theme) private var t
    let text: String
    var actionTitle: String = ""
    var action: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            SBIcon(.warn, size: 13).foregroundStyle(t.amber)
            Text(text).font(.sb(12)).foregroundStyle(t.amber)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !actionTitle.isEmpty {
                SBButton(actionTitle, size: .small, action: action)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .contain)
    }
}

/// A setting that cannot be changed, shown with a lock: "Move to Trash".
struct SettingsFixedValue: View {
    @Environment(\.theme) private var t
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            SBIcon(.lock, size: 14)
            Text(text).font(.sb(12.5)).lineLimit(1)
        }
        .foregroundStyle(t.ink2)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(text), cannot be changed")
    }
}

/// The rows of a list of paths, each with a button that takes it off the list, and a foot
/// with the button that adds one. Scrolls inside itself past `visibleRows`, so the pane
/// around it never has to.
struct SettingsPathRows: View {
    @Environment(\.theme) private var t
    let paths: [String]
    /// What the list says while it is empty.
    let empty: String
    let addTitle: String
    var visibleRows = 5
    let onAdd: () -> Void
    let onRemove: (String) -> Void

    private static let rowHeight: CGFloat = 40

    var body: some View {
        VStack(spacing: 0) {
            if paths.isEmpty {
                Text(empty).font(.sb(12.5)).foregroundStyle(t.ink3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .frame(height: Self.rowHeight)
            } else if paths.count > visibleRows {
                ScrollView { rows }
                    .frame(height: CGFloat(visibleRows) * Self.rowHeight + CGFloat(visibleRows - 1))
            } else {
                rows
            }
            Hairline()
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                SBButton(addTitle, size: .small, icon: .plus, action: onAdd)
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(paths.enumerated()), id: \.element) { index, path in
                if index > 0 { Hairline() }
                HStack(spacing: 10) {
                    SBIcon(.folder, size: 16).foregroundStyle(t.ink3)
                    Text(path).font(.sbMono(12)).foregroundStyle(t.ink)
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button {
                        onRemove(path)
                    } label: {
                        SBIcon(.close, size: 13, weight: .semibold)
                            .foregroundStyle(t.ink3)
                            .frame(width: 24, height: 24)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(path) from the list")
                    .help("Remove from the list")
                }
                .padding(.leading, 14)
                .padding(.trailing, 9)
                .frame(height: Self.rowHeight)
                .hoverRow()
            }
        }
    }
}

/// The folder and file picker of the path lists.
enum SettingsPicker {
    /// A panel is up. A second press of an "Add" button must not stack another one on it.
    private static var isOpen = false

    /// Lets the user pick folders (and files, if asked). Returns what was picked, or
    /// nothing if the panel was cancelled or one is open already.
    static func pick(message: String, prompt: String, files: Bool) async -> [URL] {
        guard !isOpen else { return [] }
        isOpen = true
        defer { isOpen = false }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = files
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.message = message
        panel.prompt = prompt
        let response: NSApplication.ModalResponse
        if let window = NSApp.keyWindow {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = await panel.begin()
        }
        return response == .OK ? panel.urls : []
    }
}

/// The words for the choices in the menus of Settings.
enum SettingsChoices {
    enum SizeUnit: Sendable { case kilobytes, megabytes, gigabytes }

    /// "7 days", "1 day".
    static func days(_ n: Int) -> String {
        L("\(n) days")
    }

    /// An age as people say it: "3 months", "1 year", "45 days".
    static func age(_ days: Int) -> String {
        if days > 0, days % 365 == 0 {
            let years = days / 365
            return L("\(years) years")
        }
        if days >= 60, days % 30 == 0 {
            return L("\(days / 30) months")
        }
        return Self.days(days)
    }

    /// "1 GB", "250 MB": a size as Sauber shows sizes, without a trailing ".0".
    static func size(_ bytes: Int64, units: ByteUnits) -> String {
        let parts = ByteFormat.parts(bytes, units: units)
        let value = parts.value.hasSuffix(".0") ? String(parts.value.dropLast(2)) : parts.value
        return "\(value) \(parts.unit)"
    }

    /// A number of kilobytes, megabytes or gigabytes in bytes, counted the way the user
    /// has sizes shown: 1000 to the next unit, or 1024.
    static func bytes(_ count: Int64, _ unit: SizeUnit, units: ByteUnits) -> Int64 {
        let step: Int64 = units == .decimal ? 1000 : 1024
        switch unit {
        case .kilobytes: return count * step
        case .megabytes: return count * step * step
        case .gigabytes: return count * step * step * step
        }
    }

    /// The options of a menu of day counts. The value in use is always among them, also
    /// when it is not one Sauber offers (a settings file edited by hand).
    static func dayOptions(_ offered: [Int], current: Int, title: (Int) -> String) -> [(id: Int, title: String)] {
        var values = offered
        if !values.contains(current) { values.append(current) }
        return values.sorted().map { (id: $0, title: title($0)) }
    }

    /// The options of a menu of sizes, with the value in use always among them.
    static func sizeOptions(
        _ offered: [(Int64, SizeUnit)], current: Int64, units: ByteUnits, title: (String) -> String = { $0 }
    ) -> [(id: Int64, title: String)] {
        var values = offered.map { bytes($0.0, $0.1, units: units) }
        if !values.contains(current) { values.append(current) }
        return values.sorted().map { (id: $0, title: title(size($0, units: units))) }
    }

    static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// The name of a weekday counted from 1, Sunday, in English: what an agent is told and says.
    static func weekday(_ number: Int) -> String {
        weekdays[min(max(number, 1), 7) - 1]
    }

    /// The name of a weekday counted from 1, Sunday, as the screen shows it.
    static func weekdayName(_ number: Int) -> String {
        switch min(max(number, 1), 7) {
        case 1: L("Sunday")
        case 2: L("Monday")
        case 3: L("Tuesday")
        case 4: L("Wednesday")
        case 5: L("Thursday")
        case 6: L("Friday")
        default: L("Saturday")
        }
    }

    /// "Mondays at 10:00": when the weekly scan runs. One text for each day, because a
    /// language says "every Monday" in its own way.
    static func weekly(_ number: Int, hour: Int) -> String {
        let time = Self.hour(hour)
        return switch min(max(number, 1), 7) {
        case 1: L("Sundays at \(time)")
        case 2: L("Mondays at \(time)")
        case 3: L("Tuesdays at \(time)")
        case 4: L("Wednesdays at \(time)")
        case 5: L("Thursdays at \(time)")
        case 6: L("Fridays at \(time)")
        default: L("Saturdays at \(time)")
        }
    }

    /// "10:00"
    static func hour(_ hour: Int) -> String {
        String(format: "%02d:00", min(max(hour, 0), 23))
    }
}
