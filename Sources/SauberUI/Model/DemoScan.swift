import SauberCore

/// A scan of the sample disk, as it stands when `progress` of it is done. The demo plays it,
/// and the pictures and films show moments of it. Nothing is read from the disk.
nonisolated struct DemoScan: Equatable {
    enum Step: Equatable { case waiting, running, finished }

    /// How long the scan says it takes, and how long the demo takes to play it.
    static let seconds = 66.0
    static let playedIn = 6.0
    /// The moment the Scanning picture shows.
    static let pictured = DemoScan(progress: 0.62)

    let progress: Double

    /// The share of what is safe to clear that has turned up. It comes in steps, kind by kind.
    var found: Double {
        let steps: [(at: Double, share: Double)] = [
            (0, 0), (0.06, 0.02), (0.16, 0.12), (0.30, 0.30), (0.45, 0.47), (0.62, 0.63), (0.74, 0.86), (0.88, 1), (1, 1),
        ]
        guard let next = steps.firstIndex(where: { $0.at >= progress }), next > 0 else { return progress <= 0 ? 0 : 1 }
        let a = steps[next - 1], b = steps[next]
        return a.share + (b.share - a.share) * (progress - a.at) / (b.at - a.at)
    }

    var secondsLeft: Int { max(Int((Self.seconds * (1 - progress)).rounded()), 1) }

    /// The folder it is in.
    var activity: String {
        let folders = [
            "~/Library/Logs/Cloudkeep", "~/Library/Logs/DiagnosticReports", "~/Library/Caches/com.lumen.music/covers",
            "~/Library/Caches/com.lumen.music/streams", "~/Library/Caches/com.pixelbarn.photo/previews",
            "~/Library/Caches/com.parley.chat/pictures", "~/Library/Caches/com.tidemark.video/offline/previews",
            "~/Library/Caches/tidemark-video-updater", "~/Library/Caches/com.apple.Safari", "~/Movies/Family Videos",
            "~/Downloads",
        ]
        return folders[min(max(Int(progress * Double(folders.count)), 0), folders.count - 1)]
    }

    func step(of section: SectionID) -> Step {
        let (starts, ends): (Double, Double) = switch section {
        case .systemJunk: (0, 0.88)
        case .developer: (0.55, 0.9)
        case .largeFiles: (0.7, 0.98)
        case .startup: (0, 0.2)
        case .applications: (0.1, 0.8)
        default: (0.8, 0.99)
        }
        return progress < starts ? .waiting : progress < ends ? .running : .finished
    }
}
