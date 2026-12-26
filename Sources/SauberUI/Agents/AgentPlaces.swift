import SauberCore
import SwiftUI

/// Something on a screen that an agent can point at and read the name of: a button, a row,
/// a tab, a setting. SwiftUI's views cannot be searched from outside, so each says where it is.
struct AgentPlace: Equatable {
    enum Kind: String { case button, row, tab, setting, heading, summary, section, area }

    /// "button:Scan", "row:logs/com.example": stable as long as the thing is.
    var id: String
    var label: String
    var kind: Kind
    /// "on", "selected": what it shows beside its name.
    var value: String?
    var spot = AgentSpot()
}

/// Where something is, in the coordinates of its window's content.
nonisolated struct AgentSpot: Equatable, Sendable {
    var frame = CGRect.zero
    /// Not scrolled out of sight.
    var isVisible = true
}

/// The places of one window.
@Observable
final class AgentBoard {
    static nonisolated let space = "sauber.window"

    private(set) var places: [UUID: AgentPlace] = [:]
    /// The size of the window's content.
    var size = CGSize.zero
    /// A question of the screen's own is open, one that is not a sheet of the window.
    var isAsking = false
    /// A row that a list is asked to bring into sight, by its id. The number makes asking
    /// for the same row twice two requests.
    private(set) var wanted: (row: String, count: Int) = ("", 0)

    func put(_ place: AgentPlace, for key: UUID) {
        if places[key] != place { places[key] = place }
    }

    func take(_ key: UUID) { places[key] = nil }

    func bringIntoSight(row: String) { wanted = (row, wanted.count + 1) }

    /// What can be seen, from top to bottom and left to right.
    var visible: [AgentPlace] {
        let window = CGRect(origin: .zero, size: size)
        return places.values.filter { place in
            place.spot.isVisible && !place.spot.frame.isEmpty && (size == .zero || window.intersects(place.spot.frame))
        }.sorted { a, b in
            let a = a.spot.frame, b = b.spot.frame
            return abs(a.minY - b.minY) > 6 ? a.minY < b.minY : a.minX < b.minX
        }
    }

    /// Finds something by its identifier.
    func find(id: String) -> AgentPlace? { visible.first { $0.id.caseInsensitiveCompare(id) == .orderedSame } }

    /// Finds something by the words on it: all of them, or else the start, or else a part.
    func find(label: String) -> [AgentPlace] {
        let words = label.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return [] }
        let all = visible
        for fits in [{ (text: String) in text == words }, { $0.hasPrefix(words) }, { $0.contains(words) }] {
            let found = all.filter { fits($0.label.lowercased()) }
            if !found.isEmpty { return found }
        }
        return []
    }
}

/// A row of a table that has a name to read out.
protocol AgentNamed {
    var agentName: String { get }
}

extension LargeFile: AgentNamed { var agentName: String { name } }
extension InstalledApp: AgentNamed { var agentName: String { name } }
extension Leftover: AgentNamed { var agentName: String { name } }
extension StartupItem: AgentNamed { var agentName: String { name } }
extension PrivacyTrace: AgentNamed { var agentName: String { name } }
extension DuplicatesModel.Row: AgentNamed {
    var agentName: String {
        switch content {
        case .set(let set): set.name
        case .more(let sets): L("\(sets.count) more")
        }
    }
}

extension EnvironmentValues {
    /// Set in windows an agent can point in. Screenshots and previews have none.
    @Entry var agentBoard: AgentBoard?
}

extension View {
    /// Lets agents find this by `id` and by the words on it.
    func agentPlace(_ kind: AgentPlace.Kind, _ label: String, id: String? = nil, value: String? = nil) -> some View {
        modifier(PlaceOnBoard(place: AgentPlace(id: "\(kind.rawValue):\(id ?? label)", label: label, kind: kind, value: value)))
    }

    /// Agents leave the window alone while the screen asks something.
    func holdsAgents(_ isAsking: Bool) -> some View { modifier(HoldsAgents(isAsking: isAsking)) }

    /// For a list of rows: brings the row an agent asks for into sight.
    func bringsAgentRows<ID: Hashable>(_ ids: [ID]) -> some View { modifier(BringsRows(ids: ids)) }
}

private struct PlaceOnBoard: ViewModifier {
    @Environment(\.agentBoard) private var board
    @State private var key = UUID()
    let place: AgentPlace

    func body(content: Content) -> some View {
        if let board {
            content
                .onGeometryChange(for: AgentSpot.self) { proxy in
                    let here = CGRect(origin: .zero, size: proxy.size)
                    let seen = proxy.bounds(of: .scrollView).map { $0.intersects(here) } ?? true
                    return AgentSpot(frame: proxy.frame(in: .named(AgentBoard.space)), isVisible: seen)
                } action: { spot in
                    var place = place
                    place.spot = spot
                    board.put(place, for: key)
                }
                .onChange(of: place) { _, new in
                    var new = new
                    new.spot = board.places[key]?.spot ?? AgentSpot()
                    board.put(new, for: key)
                }
                .onDisappear { board.take(key) }
        } else {
            content
        }
    }
}

private struct HoldsAgents: ViewModifier {
    @Environment(\.agentBoard) private var board
    let isAsking: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: isAsking, initial: true) { board?.isAsking = isAsking }
            .onDisappear { board?.isAsking = false }
    }
}

private struct BringsRows<ID: Hashable>: ViewModifier {
    @Environment(\.agentBoard) private var board
    let ids: [ID]

    func body(content: Content) -> some View {
        if let board {
            ScrollViewReader { reader in
                content.onChange(of: board.wanted.count, initial: true) {
                    guard let id = ids.first(where: { "\($0)" == board.wanted.row }) else { return }
                    reader.scrollTo(id, anchor: .center)
                }
            }
        } else {
            content
        }
    }
}
