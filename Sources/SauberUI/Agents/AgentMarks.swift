import SauberCore
import SwiftUI

/// Something an agent drew over a window to show what it means. It lives in memory only and
/// never changes what is underneath.
struct AgentMark: Identifiable, Equatable {
    enum Shape: String, CaseIterable { case pointer, outline, circle, highlight, underline, arrow, note, step, stroke }
    enum Color: String, CaseIterable { case blue, green, amber, red }

    /// Where a mark is. Shares are of the window's content, from the top left.
    enum Anchor: Equatable {
        /// A control or a row, followed as it moves.
        case place(String)
        case point(CGPoint)
        case area(CGRect)
    }

    let id = UUID()
    var shape: Shape
    var color: Color = .blue
    var at: Anchor
    /// Where an arrow starts.
    var from: Anchor?
    var text = ""
    /// The figure in a step.
    var number = 1
    /// The line of a stroke, in shares of the window.
    var points: [CGPoint] = []
    var ends: Date?
}

/// The marks on one window.
@Observable
final class AgentMarks {
    static let perCall = 12, onScreen = 40, strokePoints = 300, letters = 200

    private(set) var all: [AgentMark] = []
    @ObservationIgnored private var ending: Task<Void, Never>?

    func add(_ marks: [AgentMark]) {
        all.append(contentsOf: marks)
        if all.count > Self.onScreen { all.removeFirst(all.count - Self.onScreen) }
        watchTheClock()
    }

    func remove(_ mark: AgentMark) { all.removeAll { $0.id == mark.id } }

    func clear() {
        ending?.cancel()
        if !all.isEmpty { all = [] }
    }

    private func watchTheClock() {
        ending?.cancel()
        guard let next = all.compactMap(\.ends).min() else { return }
        ending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled, let self else { return }
            let now = Date()
            self.all.removeAll { $0.ends.map { $0 <= now } ?? false }
            self.watchTheClock()
        }
    }
}

// MARK: - Reading them from a call

extension AgentMark {
    /// The shape of one mark, for the tool's schema.
    static var schema: JSON {
        let share: JSON = ["type": "number", "minimum": 0, "maximum": 1]
        let target: JSON = [
            "type": "object",
            "description": "One of: id (from sauber_gui_state with controls), label (the words on it), at ([x, y]) or area ([x, y, width, height]), as shares of the window from 0 to 1.",
            "properties": [
                "id": ["type": "string"], "label": ["type": "string"],
                "at": ["type": "array", "items": share, "minItems": 2, "maxItems": 2],
                "area": ["type": "array", "items": share, "minItems": 4, "maxItems": 4],
            ],
        ]
        return [
            "type": "object", "required": ["shape"], "additionalProperties": false,
            "properties": [
                "shape": ["type": "string", "enum": .strings(Shape.allCases.map(\.rawValue))],
                "target": target,
                "from": target.adding(["description": "Where an arrow starts. Left out, it comes from beside the target."]),
                "text": ["type": "string", "maxLength": .count(AgentMarks.letters)],
                "color": ["type": "string", "enum": .strings(Color.allCases.map(\.rawValue))],
                "seconds": ["type": "number", "description": "How long it stays. Left out, it stays until the screen changes or it is cleared."],
                "points": ["type": "array", "maxItems": .count(AgentMarks.strokePoints), "description": "A stroke: [x, y] pairs as shares of the window.", "items": ["type": "array", "items": share]],
            ],
        ]
    }

    /// Reads one mark and finds what it is about on a board.
    static func read(_ json: JSON, number: Int, on board: AgentBoard) throws(AgentRefusal) -> AgentMark {
        guard let shape = json["shape"]?.string.flatMap(Shape.init) else {
            throw .badRequest("shape must be one of: \(Shape.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        let known = ["shape", "target", "from", "text", "color", "seconds", "points"]
        if let stranger = json.object?.keys.sorted().first(where: { !known.contains($0) }) {
            throw .badRequest("A mark has no \"\(stranger)\". It has: \(known.joined(separator: ", ")).")
        }
        var color = Color.blue
        if let name = json["color"] {
            guard let found = name.string.flatMap(Color.init) else {
                throw .badRequest("color must be one of: \(Color.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            color = found
        }
        let text = String((json["text"]?.string ?? "").unicodeScalars.map { $0.properties.generalCategory == .control ? " " : Character($0) })
        guard text.count <= AgentMarks.letters else { throw .badRequest("text may have \(AgentMarks.letters) characters.") }
        let points = (json["points"]?.array ?? []).compactMap(point)
        if shape == .stroke {
            guard points.count >= 2, points.count <= AgentMarks.strokePoints, points.count == json["points"]?.array?.count else {
                throw .badRequest("A stroke needs 2 to \(AgentMarks.strokePoints) points, each [x, y] from 0 to 1.")
            }
        }
        let anchor: Anchor
        if let target = json["target"] {
            anchor = try read(target, on: board)
        } else if shape == .stroke {
            anchor = .point(points[0])
        } else {
            throw .badRequest("A \(shape.rawValue) needs a target.")
        }
        var from: Anchor?
        if let start = json["from"] { from = try read(start, on: board) }
        let seconds = json["seconds"]?.double.map { min(max($0, 1), 600) }
        return AgentMark(
            shape: shape, color: color, at: anchor, from: from, text: text, number: number, points: points,
            ends: seconds.map { Date().addingTimeInterval($0) })
    }

    private static func read(_ target: JSON, on board: AgentBoard) throws(AgentRefusal) -> Anchor {
        if let id = target["id"]?.string {
            guard board.find(id: id) != nil else {
                throw .notFound("\"\(id)\" is not on the screen right now. sauber_gui_state with controls: true lists what is.")
            }
            return .place(id)
        }
        if let label = target["label"]?.string {
            guard let found = board.find(label: label).first else {
                throw .notFound("Nothing on the screen says \"\(label)\". sauber_gui_state with controls: true lists what is there.")
            }
            return .place(found.id)
        }
        if let at = target["at"].flatMap(point) { return .point(at) }
        if let area = target["area"]?.array?.compactMap(\.double), area.count == 4, area.allSatisfy({ (0...1).contains($0) }) {
            return .area(CGRect(x: area[0], y: area[1], width: area[2], height: area[3]))
        }
        throw .badRequest("A target needs id, label, at ([x, y]) or area ([x, y, width, height]), as shares from 0 to 1.")
    }

    private static func point(_ json: JSON) -> CGPoint? {
        guard let pair = json.array?.compactMap(\.double), pair.count == 2, pair.allSatisfy({ (0...1).contains($0) }) else { return nil }
        return CGPoint(x: pair[0], y: pair[1])
    }
}

// MARK: - Drawing them

/// The layer over a window's content that marks are drawn in. Everything but the marks' own
/// close buttons goes through to what is underneath.
struct AgentMarksLayer: View {
    let view: AgentWindow.View

    var body: some View {
        // Read only while there is something to draw, so a window without marks does not
        // follow every move of every button.
        if !view.marks.all.isEmpty {
            GeometryReader { geo in
                ForEach(view.marks.all) { mark in
                    if let frame = frame(mark.at, in: geo.size) {
                        AgentMarkView(
                            mark: mark, frame: frame, start: mark.from.flatMap { self.frame($0, in: geo.size) }, size: geo.size
                        ) { view.marks.remove(mark) }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Marks an agent made")
        }
    }

    private func frame(_ anchor: AgentMark.Anchor, in size: CGSize) -> CGRect? {
        switch anchor {
        case .place(let id): view.board.find(id: id)?.spot.frame
        case .point(let p): CGRect(x: p.x * size.width, y: p.y * size.height, width: 0, height: 0)
        case .area(let r): CGRect(x: r.minX * size.width, y: r.minY * size.height, width: r.width * size.width, height: r.height * size.height)
        }
    }
}

private struct AgentMarkView: View {
    @Environment(\.theme) private var t
    let mark: AgentMark
    let frame: CGRect
    let start: CGRect?
    let size: CGSize
    let close: () -> Void

    private var tint: Color {
        switch mark.color {
        case .blue: .hex(t.isDark ? 0x6AB7FF : 0x1769C2)
        case .green: .hex(t.isDark ? 0x5FE0A8 : 0x0B7F52)
        case .amber: t.amber
        case .red: t.red
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            shape.allowsHitTesting(false)
            if hasBubble { bubble }
        }
    }

    private var hasBubble: Bool { mark.shape == .note || !mark.text.isEmpty }

    @ViewBuilder private var shape: some View {
        let around = frame.insetBy(dx: -4, dy: -4)
        switch mark.shape {
        case .outline:
            RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(tint, lineWidth: 2.5)
                .frame(width: around.width, height: around.height).offset(x: around.minX, y: around.minY)
        case .circle:
            let wide = frame.insetBy(dx: -max(frame.width * 0.12, 10), dy: -max(frame.height * 0.2, 8))
            Ellipse().stroke(tint, lineWidth: 2.5)
                .frame(width: wide.width, height: wide.height).offset(x: wide.minX, y: wide.minY)
        case .highlight:
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(0.24))
                .frame(width: around.width, height: around.height).offset(x: around.minX, y: around.minY)
        case .underline:
            Capsule().fill(tint).frame(width: max(frame.width, 24), height: 3).offset(x: frame.minX, y: frame.maxY + 1)
        case .pointer:
            // The agent's own arrow, not the person's.
            Image(systemName: "cursorarrow").font(.system(size: 26, weight: .semibold)).foregroundStyle(tint)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                .offset(x: min(frame.midX, size.width - 26), y: min(frame.midY, size.height - 30))
        case .arrow:
            ArrowLine(from: tail, to: edge(towards: tail)).stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        case .step:
            Text("\(mark.number)").font(.sb(13, .semibold)).foregroundStyle(t.isDark ? Color.black : .white)
                .frame(width: 24, height: 24).background(tint, in: Circle())
                .offset(x: max(frame.minX - 12, 2), y: max(frame.minY - 12, 2))
        case .stroke:
            Path { path in
                path.addLines(mark.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
            }.stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        case .note: EmptyView()
        }
    }

    /// Where an arrow starts.
    private var tail: CGPoint {
        start.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: max(frame.minX - 90, 12), y: max(frame.minY - 60, 12))
    }

    /// Where an arrow from there meets the edge of what it points at.
    private func edge(towards from: CGPoint) -> CGPoint {
        let around = frame.insetBy(dx: -5, dy: -5)
        return CGPoint(x: min(max(from.x, around.minX), around.maxX), y: min(max(from.y, around.minY), around.maxY))
    }

    /// The words, below what they are about, or above it near the bottom of the window. Those
    /// of an arrow are at its start, away from the line.
    private var bubble: some View {
        let width: CGFloat = 250
        let isArrow = mark.shape == .arrow
        let frame = isArrow ? CGRect(x: tail.x - 40, y: tail.y, width: 0, height: 0) : self.frame
        let below = isArrow ? tail.y > self.frame.midY || tail.y < 60 : frame.maxY + 78 < size.height
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(mark.text).font(.sb(12.5, .medium)).foregroundStyle(t.ink).lineLimit(6).fixedSize(horizontal: false, vertical: true)
                .allowsHitTesting(false)
            Button(action: close) {
                SBIcon(.close, size: 11, weight: .semibold).foregroundStyle(t.ink3).frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove this mark")
        }
        .padding(.leading, 11).padding(.trailing, 5).padding(.vertical, 6)
        .background(t.panel2, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(tint, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.28), radius: 8, y: 3)
        .frame(width: width, alignment: .leading)
        .frame(height: 0, alignment: below ? .top : .bottom)
        .offset(
            x: min(max(mark.shape == .pointer ? frame.midX + 16 : frame.minX, 8), max(size.width - width - 8, 8)),
            y: below ? (mark.shape == .pointer ? frame.midY + 28 : frame.maxY + 10) : frame.minY - 10)
    }
}

private struct ArrowLine: Shape {
    let from: CGPoint, to: CGPoint

    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        let angle = atan2(to.y - from.y, to.x - from.x)
        for side in [CGFloat.pi * 0.83, -CGFloat.pi * 0.83] {
            path.move(to: to)
            path.addLine(to: CGPoint(x: to.x + 13 * cos(angle + side), y: to.y + 13 * sin(angle + side)))
        }
        return path
    }
}
