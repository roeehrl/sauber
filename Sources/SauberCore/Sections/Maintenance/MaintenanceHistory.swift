import Foundation

/// When each task last ran. The activity log forgets after a number of days; this small
/// file does not, so "Never run" on a row is true and "Last run 4 months ago" is possible.
public struct MaintenanceHistory: Sendable, Codable, Equatable {
    /// By task, under the task's raw name.
    public var runs: [String: MaintenanceRun]

    public init(runs: [String: MaintenanceRun] = [:]) {
        self.runs = runs
    }

    public subscript(id: MaintenanceTaskID) -> MaintenanceRun? {
        get { runs[id.rawValue] }
        set { runs[id.rawValue] = newValue }
    }

    public static func file(_ context: AppContext) -> URL {
        context.paths.state.appendingPathComponent("maintenance-history.json")
    }

    /// What is on disk, or nothing. The demo never reads the disk.
    public static func load(_ context: AppContext) -> MaintenanceHistory {
        guard !context.isDemo, let data = try? Data(contentsOf: file(context)) else { return MaintenanceHistory() }
        return (try? decoder.decode(MaintenanceHistory.self, from: data)) ?? MaintenanceHistory()
    }

    /// Writes the history. The demo never writes.
    public func save(_ context: AppContext) {
        guard !context.isDemo, let data = try? Self.encoder.encode(self) else { return }
        try? FileManager.default.createDirectory(at: context.paths.state, withIntermediateDirectories: true)
        try? data.write(to: Self.file(context), options: .atomic)
    }

    /// The history with the activity log laid over it: for each task, whichever of the two
    /// knows the later run.
    public func merged(with entries: [ActivityEntry]) -> MaintenanceHistory {
        var merged = self
        for id in MaintenanceTaskID.allCases {
            // An entry names its task. One from before entries did is known by its title.
            guard let entry = entries
                .filter({ $0.kind == .maintenance && ($0.task.map { $0 == id.rawValue } ?? ($0.title == id.title)) })
                .max(by: { $0.date < $1.date })
            else { continue }
            if let known = merged[id], known.date >= entry.date { continue }
            merged[id] = MaintenanceRun(date: entry.date, result: entry.result, ok: !MaintenanceText.isFailure(entry))
        }
        return merged
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
