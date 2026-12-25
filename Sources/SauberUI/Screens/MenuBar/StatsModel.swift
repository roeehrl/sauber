import Observation
import SauberCore
import SwiftUI

/// Live figures for the menu bar: processor, memory and network, and what the Trash
/// holds. It reads the system only while the popover is open.
@Observable
public final class StatsModel {
    public let context: AppContext

    /// Processor, memory and network as of the last sample.
    public private(set) var figures: LiveFigures = .waiting
    /// What is in the Trash, or nil when that is not known (macOS will not let Sauber
    /// look, or nobody has looked yet).
    public private(set) var trash: TrashStatus?
    public private(set) var isEmptyingTrash = false
    /// Why the Trash could not be emptied completely, if it could not.
    public private(set) var trashProblem: String?
    /// True while the popover is open and the figures are being read.
    public private(set) var isSampling = false

    /// How often the figures are read while the popover is open.
    public static let interval: Duration = .seconds(1)

    @ObservationIgnored private let sampler = StatsSampler()
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// The popover is showing. It can say so more than once; only the first time counts.
    @ObservationIgnored private var isOpen = false

    public init(context: AppContext) {
        self.context = context
    }

    /// The figures in the mockup. Nothing is read.
    public func loadDemo() {
        figures = .demo
        trash = .demo(now: context.env.now())
        trashProblem = nil
    }

    // MARK: - While the popover is open

    /// The popover opened: start reading, once a second. In the demo nothing is read.
    public func start() {
        guard !context.isDemo, !isOpen else { return }
        isOpen = true
        Task { await refreshTrash() }
        // Settings, Menu Bar can turn the figures off. Then nothing is sampled at all.
        guard context.settings.value.menuBarLiveFigures else { return }
        isSampling = true
        let sampler = self.sampler
        loop = Task { [weak self] in
            // Start from a fresh reading: figures measured across the time the popover was
            // closed would be an average of that whole time.
            await sampler.reset()
            var first = true
            while !Task.isCancelled {
                let figures = await sampler.sample()
                guard let self, !Task.isCancelled else { return }
                self.figures = figures
                // The first reading has nothing to compare with, so the second follows
                // quickly. After that, once a second.
                try? await Task.sleep(for: first ? .milliseconds(350) : Self.interval)
                first = false
            }
        }
    }

    /// The popover closed: stop reading.
    public func stop() {
        isOpen = false
        loop?.cancel()
        loop = nil
        isSampling = false
    }

    // MARK: - Trash

    /// Looks into the Trash again. Reads only.
    public func refreshTrash() async {
        if context.isDemo { return }
        let env = context.env
        let status = await TrashStatus.read(env)
        guard !isEmptyingTrash else { return }
        trash = status
    }

    /// Empties the Trash. The popover asks first. Everything goes through the clean
    /// engine, which checks the path, deletes and writes the log.
    public func emptyTrash() async {
        guard let status = trash, !status.isEmpty, !isEmptyingTrash else { return }
        if context.isDemo {
            // The demo only changes what is shown.
            trash = TrashStatus(bytes: 0, items: 0, oldest: nil)
            return
        }
        guard let request = TrashStatus.emptyRequest(context.env) else {
            // Not a folder Sauber will empty (it is missing, or a link to somewhere else).
            trashProblem = "The Trash is not an ordinary folder"
            return
        }
        isEmptyingTrash = true
        let summary = await context.engine.run([request], logTitle: "Empty Trash")
        let failed = summary.outcomes.reduce(0) { $0 + $1.failures.count }
        trashProblem = failed > 0
            ? "\(Fmt.count(failed, "item")) could not be deleted"
            : nil
        isEmptyingTrash = false
        await refreshTrash()
    }
}
