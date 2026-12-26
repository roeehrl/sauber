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
    /// Why the Trash was not emptied, or not completely, if it was not.
    public private(set) var trashProblem: String?
    /// True while the popover is open and the figures are being read.
    public private(set) var isSampling = false

    /// How often the figures are read while the popover is open.
    public static let interval: Duration = .seconds(1)

    @ObservationIgnored private let sampler = StatsSampler()
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// The look into the Trash that is under way, if one is.
    @ObservationIgnored private var trashLook: Task<Void, Never>?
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
        // What went wrong the last time the popover was open is old news.
        if !isEmptyingTrash { trashProblem = nil }
        lookIntoTrash()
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
        // A big Trash takes a while to measure. Nobody is waiting for the answer now.
        trashLook?.cancel()
        trashLook = nil
    }

    // MARK: - Trash

    /// Looks into the Trash again. Reads only.
    public func refreshTrash() async {
        if context.isDemo { return }
        let status = await TrashStatus.read(context.env)
        // A look that was called off says nothing, and one that ran while the Trash was
        // being emptied saw it half empty.
        guard !Task.isCancelled, !isEmptyingTrash else { return }
        trash = status
    }

    /// Starts a look into the Trash in place of the one that may be under way.
    private func lookIntoTrash() {
        trashLook?.cancel()
        trashLook = Task { [weak self] in await self?.refreshTrash() }
    }

    /// Empties the Trash. The popover asks first and hands over what its question named.
    /// The Trash is looked into once more before anything is deleted: if it no longer
    /// holds what the user agreed to delete, nothing is deleted and the popover shows what
    /// is there now, so the question can be asked again with the right figures.
    ///
    /// Everything goes through the clean engine, which checks the path, deletes and writes
    /// the log.
    ///
    /// - Parameter confirmed: What the question named. Nil stands for what is shown now.
    public func emptyTrash(confirmed: TrashStatus? = nil) async {
        guard let agreed = confirmed ?? trash, !agreed.isEmpty, !isEmptyingTrash else { return }
        if context.isDemo {
            // The demo only changes what is shown.
            trash = TrashStatus(bytes: 0, items: 0, oldest: nil)
            return
        }
        isEmptyingTrash = true
        defer { isEmptyingTrash = false }
        trashLook?.cancel()
        trashProblem = nil

        let env = context.env
        guard let now = await TrashStatus.read(env) else {
            // macOS no longer lets Sauber look, or the Trash is not a folder any more.
            trash = nil
            return
        }
        guard now.holdsTheSame(as: agreed) else {
            trash = now
            trashProblem = now.isEmpty ? nil : "The Trash has changed. Nothing was deleted"
            return
        }
        guard let request = TrashStatus.emptyRequest(env, seen: now) else {
            // Not a folder Sauber will empty (it is missing, or a link to somewhere else).
            trashProblem = "The Trash is not an ordinary folder"
            return
        }
        let summary = await context.engine.run([request], logTitle: "Empty Trash")
        let failed = summary.outcomes.reduce(0) { $0 + $1.failures.count }
        trash = await TrashStatus.read(env)
        trashProblem = failed > 0 ? "\(Fmt.count(failed, "item")) could not be deleted" : nil
    }
}
