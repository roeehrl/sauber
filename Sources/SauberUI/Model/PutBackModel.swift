import Foundation
import Observation
import SauberCore

/// What Sauber moved to the Trash and can still put back where it was. Finder's own "Put
/// Back" does not know about files another app threw away.
@Observable
public final class PutBackModel {
    private let context: AppContext
    /// Newest first.
    public private(set) var items: [TrashedItem] = []
    public private(set) var isWorking = false
    /// Why something could not be put back.
    public private(set) var problem: String?
    /// The sheet with the list is open.
    public var isShowing = false

    public init(context: AppContext) {
        self.context = context
    }

    /// Looks again at what is still in the Trash.
    public func refresh() async {
        guard !context.isDemo else { return }
        let found = await context.journal.restorable()
        if found != items { items = found }
    }

    /// Moves these back to where they were. What is in the way of one does not stop the others.
    @discardableResult
    public func putBack(_ ids: Set<UUID>) async -> (restored: [String], problems: [String]) {
        guard !isWorking else { return ([], ["Something else is being put back."]) }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        var restored: [TrashedItem] = [], problems: [String] = []
        for id in ids.subtracting(items.map(\.id)) { problems.append("\(id.uuidString): it is no longer in the Trash") }
        for item in items where ids.contains(item.id) {
            do {
                try await context.journal.putBack(item.id)
                restored.append(item)
            } catch {
                problems.append("\(item.original): \(error)")
            }
        }
        if !restored.isEmpty {
            let bytes = restored.reduce(Int64(0)) { $0 + $1.bytes }
            await context.log.record(ActivityEntry(
                kind: .clean, title: "Put Back", result: "\(Fmt.count(restored.count, "item")) back where they were", bytes: bytes,
                items: restored.count, details: restored.map { ActivityDetail(path: $0.original, bytes: $0.bytes) }))
        }
        await refresh()
        problem = problems.first
        return (restored.map(\.original), problems)
    }
}
