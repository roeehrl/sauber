import Foundation
import SauberCore

/// The small files in which the app remembers something between two launches. The demo has
/// none: it neither reads nor writes them.
nonisolated struct StateFile: Sendable {
    let url: URL
    private let isDemo: Bool

    init(_ name: String, _ context: AppContext) {
        url = context.paths.state.appendingPathComponent(name)
        isDemo = context.isDemo
    }

    func read() -> Data? {
        isDemo ? nil : try? Data(contentsOf: url)
    }

    var text: String? {
        read().map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// When the file was written, or nil if there is none.
    var written: Date? {
        guard !isDemo else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    func write(_ data: Data) {
        guard !isDemo else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    func write(_ text: String) {
        write(Data(text.utf8))
    }

    /// Forgets what was noted. This only ever takes away the one file named above.
    func forget() {
        guard !isDemo else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// Where the user was when an update restarted Sauber. The new version opens there again.
/// It does not hold what the scan found: that is looked at again, so nothing is offered
/// for cleaning that is no longer there.
nonisolated struct ReopenState: Codable, Equatable, Sendable {
    var section: SectionID
    /// There was a scan to look at, or one was running.
    var hadScan: Bool

    static func file(_ context: AppContext) -> StateFile {
        StateFile("reopen.json", context)
    }

    func write(_ context: AppContext) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        Self.file(context).write(data)
    }

    /// What was noted before the restart, once: the note is gone afterwards.
    static func take(_ context: AppContext) -> ReopenState? {
        let file = file(context)
        guard let data = file.read() else { return nil }
        file.forget()
        return try? JSONDecoder().decode(ReopenState.self, from: data)
    }
}
