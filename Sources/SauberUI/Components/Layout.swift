import SauberCore
import SwiftUI

/// The frame every section sits in: a title bar with tools, the content, and nothing else.
/// Sections add their own summary line and footer inside `content`.
public struct ScreenScaffold<Tools: View, Content: View>: View {
    @Environment(\.theme) private var t
    let title: String
    let subtitle: String?
    let tools: Tools
    let content: Content

    public init(_ title: String, subtitle: String? = nil, @ViewBuilder tools: () -> Tools, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.tools = tools()
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(title).font(.sb(15, .semibold)).kerning(-0.15)
                    .accessibilityAddTraits(.isHeader)
                    .agentPlace(.heading, title, id: "screen")
                if let subtitle { Text(subtitle).font(.sb(12.5)).foregroundStyle(t.ink3) }
                Spacer(minLength: 0)
                HStack(spacing: 8) { tools }
            }
            .frame(height: 54)
            content
        }
        .padding(.horizontal, 37)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

public extension ScreenScaffold where Tools == EmptyView {
    init(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, subtitle: subtitle, tools: { EmptyView() }, content: content)
    }
}

/// The one-line summary at the top of a section: a big figure and a sentence.
public struct SummaryLine: View {
    @Environment(\.theme) private var t
    let figure: String
    let text: String

    public init(_ figure: String, _ text: String) {
        self.figure = figure
        self.text = text
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(figure).font(.sb(30, .semibold)).kerning(-0.9).tabular().lineLimit(1).fixedSize()
            Text(text).foregroundStyle(t.ink2).lineLimit(2)
            Spacer(minLength: 0)
        }
        .frame(height: 40.5)
        .padding(.top, 4)
        .padding(.bottom, 18)
        .accessibilityElement(children: .combine)
        .agentPlace(.summary, "\(figure) \(text)", id: "screen")
    }
}

/// The bar at the bottom of a section: a note on the left, the action on the right.
public struct FooterBar<Buttons: View>: View {
    @Environment(\.theme) private var t
    let note: String
    let height: CGFloat
    let buttons: Buttons

    public init(_ note: String, height: CGFloat = 76, @ViewBuilder buttons: () -> Buttons) {
        self.note = note
        self.height = height
        self.buttons = buttons()
    }

    public var body: some View {
        HStack(spacing: 10) {
            Text(note).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(2)
            Spacer(minLength: 0)
            buttons
        }
        .frame(height: height)
    }
}

public extension FooterBar where Buttons == EmptyView {
    init(_ note: String, height: CGFloat = 76) {
        self.init(note, height: height, buttons: { EmptyView() })
    }
}

/// The head of a panel: an optional icon, a title, a quiet note beside it and a figure on
/// the right.
public struct PanelHeader: View {
    @Environment(\.theme) private var t
    let title: String
    let icon: Icon?
    let tone: Tone
    let note: String?
    let trailing: String

    public init(_ title: String, icon: Icon? = nil, tone: Tone = .neutral, note: String? = nil, trailing: String = "") {
        self.title = title
        self.icon = icon
        self.tone = tone
        self.note = note
        self.trailing = trailing
    }

    public var body: some View {
        HStack(spacing: 10) {
            if let icon { IconTile(icon, size: 28, tone: tone) }
            Text(title).font(.sb(13.5, .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                .agentPlace(.heading, title)
            if let note { Text(note).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(1) }
            Spacer(minLength: 0)
            Text(trailing).font(.sb(12)).foregroundStyle(t.ink3).tabular().lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }
}

/// The smaller head used by the Overview's two lists.
public struct SmallPanelHeader: View {
    @Environment(\.theme) private var t
    let title: String
    let trailing: String

    public init(_ title: String, trailing: String = "") {
        self.title = title
        self.trailing = trailing
    }

    public var body: some View {
        HStack {
            Text(title).font(.sb(12, .semibold)).foregroundStyle(t.ink2).accessibilityAddTraits(.isHeader)
                .agentPlace(.heading, title)
            Spacer(minLength: 0)
            Text(trailing).font(.sb(11.5)).foregroundStyle(t.ink3).tabular()
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .frame(height: 40)
    }
}

/// A name over a path, for table cells.
public struct TwoLine: View {
    @Environment(\.theme) private var t
    let name: String
    let detail: String
    let strong: Bool
    let monoDetail: Bool
    let spacing: CGFloat
    let truncation: Text.TruncationMode

    public init(
        _ name: String, _ detail: String, strong: Bool = false, monoDetail: Bool = true, spacing: CGFloat = 1,
        truncation: Text.TruncationMode = .middle
    ) {
        self.name = name
        self.detail = detail
        self.strong = strong
        self.monoDetail = monoDetail
        self.spacing = spacing
        self.truncation = truncation
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(name).font(.sb(12.5, strong ? .semibold : .medium)).foregroundStyle(t.ink)
                .lineLimit(1).truncationMode(truncation)
            Text(detail).font(monoDetail ? .sbMono(11) : .sb(11.5)).foregroundStyle(t.ink3)
                .lineLimit(1).truncationMode(truncation)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A heading in small capitals over a short paragraph: "WHY IT IS SAFE".
public struct NoteBlock: View {
    @Environment(\.theme) private var t
    let title: String
    let text: String

    public init(_ title: String, _ text: String) {
        self.title = title
        self.text = text
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Eyebrow(title)
            Text(text).font(.sb(12.5)).lineSpacing(2.5).foregroundStyle(t.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The head of an inspector: an icon, a name, what kind of thing it is, and its path.
public struct InspectorHeader: View {
    @Environment(\.theme) private var t
    let icon: Icon
    let name: String
    let kind: String
    let path: String?
    let tone: Tone

    public init(_ icon: Icon, name: String, kind: String, path: String? = nil, tone: Tone = .neutral) {
        self.icon = icon
        self.name = name
        self.kind = kind
        self.path = path
        self.tone = tone
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                IconTile(icon, size: 36, tone: tone)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.sb(14, .semibold)).lineLimit(2)
                    Text(kind).font(.sb(12)).foregroundStyle(t.ink3).lineLimit(1)
                }
            }
            if let path {
                Text(path).font(.sbMono(11)).lineSpacing(3).foregroundStyle(t.ink3)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The panel on the right that explains the selected row. `actions` sit at its foot.
public struct Inspector<Content: View, Actions: View>: View {
    let width: CGFloat
    let content: Content
    let actions: Actions

    public init(width: CGFloat = 264, @ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
        self.width = width
        self.content = content()
        self.actions = actions()
    }

    public var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 14) {
                content
                Spacer(minLength: 0)
                HStack(spacing: 8) { actions }
            }
            .padding(16)
            .frame(width: width)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - Tables

/// One column of a table: a title, a share of the width, and how to draw a row's cell.
public struct SBColumn<Row> {
    public let title: String
    /// Share of the table's width, 0 to 1. The shares of all columns add up to 1.
    public let width: CGFloat
    public let alignment: Alignment
    public let cell: (Row) -> AnyView

    public init<Cell: View>(_ title: String, width: CGFloat, alignment: Alignment = .leading, @ViewBuilder cell: @escaping (Row) -> Cell) {
        self.title = title
        self.width = width
        self.alignment = alignment
        self.cell = { AnyView(cell($0)) }
    }
}

/// A table in Sauber's style: quiet header, hairlines between rows, one row highlighted.
/// Scrolls when there are more rows than fit.
public struct SBTable<Row: Identifiable>: View {
    @Environment(\.theme) private var t
    let columns: [SBColumn<Row>]
    let rows: [Row]
    /// The height of a row, its hairline included.
    let rowHeight: CGFloat
    let showsHeader: Bool
    let selection: Row.ID?
    let scrolls: Bool
    let onSelect: ((Row) -> Void)?

    public init(
        columns: [SBColumn<Row>], rows: [Row], rowHeight: CGFloat = 44, showsHeader: Bool = true,
        selection: Row.ID? = nil, scrolls: Bool = true, onSelect: ((Row) -> Void)? = nil
    ) {
        self.columns = columns
        self.rows = rows
        self.rowHeight = rowHeight
        self.showsHeader = showsHeader
        self.selection = selection
        self.scrolls = scrolls
        self.onSelect = onSelect
    }

    public var body: some View {
        GeometryReader { geo in
            let widths = columns.map { max(geo.size.width * $0.width, 0) }
            VStack(spacing: 0) {
                if showsHeader {
                    HStack(spacing: 0) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { i, col in
                            Text(col.title).font(.sb(11.5, .medium)).foregroundStyle(t.ink3).lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(width: widths[i], height: 32, alignment: col.alignment)
                        }
                    }
                    Hairline()
                }
                if scrolls {
                    ScrollView { body(widths) }.bringsAgentRows(rows.map(\.id))
                } else {
                    body(widths)
                }
            }
        }
        .frame(minHeight: scrolls ? 0 : CGFloat(rows.count) * rowHeight + (showsHeader ? 33 : 0))
    }

    /// What an agent reads for a row: what it says it is, or else its id.
    private func agentLabel(_ row: Row) -> String { (row as? any AgentNamed)?.agentName ?? "\(row.id)" }

    private func body(_ widths: [CGFloat]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 0) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { i, col in
                        col.cell(row)
                            .padding(.horizontal, 10)
                            .frame(width: widths[i], height: rowHeight - 1, alignment: col.alignment)
                    }
                }
                .font(.sb(12.5))
                .background(selection == row.id ? t.panel2 : .clear)
                .contentShape(Rectangle())
                .hoverRow()
                .onTapGesture { onSelect?(row) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selection == row.id ? .isSelected : [])
                .agentPlace(.row, agentLabel(row), id: "\(row.id)", value: selection == row.id ? "selected" : nil)
                Hairline()
            }
        }
    }
}

/// A figure in a table cell.
public struct Num: View {
    @Environment(\.theme) private var t
    let text: String
    let strong: Bool

    public init(_ text: String, strong: Bool = false) {
        self.text = text
        self.strong = strong
    }

    public var body: some View {
        Text(text).font(.sb(12.5, strong ? .semibold : .regular)).foregroundStyle(strong ? t.ink : t.ink2)
            .tabular().lineLimit(1)
    }
}

// MARK: - Formatting helpers the screens share

public nonisolated enum Fmt {
    /// "183.3 GB"
    public static func size(_ bytes: Int64, _ units: ByteUnits = .decimal) -> String {
        ByteFormat.string(bytes, units: units)
    }

    /// "3 Mar 2025", or "Today" / "Yesterday" / "3 days ago" for the last week.
    public static func day(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return L("Today") }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: y) { return L("Yesterday") }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        if days > 1, days < 7 { return L("\(days) days ago") }
        return dates(cal.component(.year, from: date) == cal.component(.year, from: now) ? "d MMM" : "d MMM yyyy").string(from: date)
    }

    /// "Today, 09:12" or "2 Mar 2025"
    public static func dayAndTime(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return L("Today, \(dates("HH:mm").string(from: date))")
        }
        return day(date, now: now)
    }

    /// Writes dates in this pattern in English, as Sauber always has. Another language gets
    /// the same parts in its own order and with its own month names.
    private static func dates(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        if Localization.language == "en" {
            f.locale = Locale(identifier: "en_GB")
            f.dateFormat = pattern
        } else {
            f.locale = Locale(identifier: Localization.language)
            f.setLocalizedDateFormatFromTemplate(pattern.replacingOccurrences(of: " ", with: ""))
        }
        return f
    }

    /// "1 minute ago", "3 hours ago", "2 days ago"
    public static func ago(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return L("never") }
        let s = max(now.timeIntervalSince(date), 0)
        if s < 60 { return L("just now") }
        if s < 3600 { return L("\(Int(s / 60)) minutes ago") }
        if s < 86_400 { return L("\(Int(s / 3600)) hours ago") }
        if s < 86_400 * 60 { return L("\(Int(s / 86_400)) days ago") }
        if s < 86_400 * 365 { return L("\(Int(s / (86_400 * 30))) months ago") }
        return L("\(Int(s / (86_400 * 365))) years ago")
    }

    public static func count(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(ByteFormat.count(n)) \(n == 1 ? singular : (plural ?? singular + "s"))"
    }
}
