import Foundation
import Synchronization

/// Asks macOS how much space there is when it clears what it can clear on demand. That is
/// the one question about a disk that another program answers, and it can wait forever: for
/// an account that never logs in, that program does not reply. So it is asked on a thread of
/// its own and given up on after a moment.
final class ClearableSpace: Sendable {
    static let shared = ClearableSpace { url in
        // A new URL each time: a URL remembers what it was told about its volume.
        let values = try? URL(fileURLWithPath: url.path)
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// How long an answer may take. It usually takes less than a tenth of a second.
    static let limit = 2.0

    private let ask: @Sendable (URL) -> Int64?
    /// Questions that were given up on and are still waiting for their answer.
    private let overdue = Mutex(0)

    init(ask: @escaping @Sendable (URL) -> Int64?) {
        self.ask = ask
    }

    /// The free space with what can be cleared, or nil if macOS does not say in time. As long
    /// as an earlier question is still waiting no other one is asked, so a silent macOS costs
    /// one wait and not one per question.
    func bytes(on url: URL, limit: TimeInterval = ClearableSpace.limit) -> Int64? {
        guard overdue.withLock({ $0 == 0 }) else { return nil }
        let reply = Reply()
        let thread = Thread { [self] in
            let found = ask(url)
            if reply.arrived(found) { overdue.withLock { $0 -= 1 } }
        }
        thread.name = "Sauber free space"
        thread.qualityOfService = .userInitiated
        thread.start()
        _ = reply.ready.wait(timeout: .now() + limit)
        return reply.take { overdue.withLock { $0 += 1 } }
    }

    /// One answer, which either arrives in time or finds that nobody waits for it any more.
    private final class Reply: Sendable {
        private enum State { case waiting, answered(Int64?), givenUp }
        let ready = DispatchSemaphore(value: 0)
        private let state = Mutex(State.waiting)

        /// Returns whether the answer came too late.
        func arrived(_ found: Int64?) -> Bool {
            let late = state.withLock { state in
                if case .givenUp = state { return true }
                state = .answered(found)
                return false
            }
            ready.signal()
            return late
        }

        /// The answer, or nil after noting that the question was given up on.
        func take(givingUp: () -> Void) -> Int64? {
            state.withLock { state in
                if case .answered(let found) = state { return found }
                state = .givenUp
                givingUp()
                return nil
            }
        }
    }
}
