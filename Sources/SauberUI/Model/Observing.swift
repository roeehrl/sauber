import Observation

/// Calls `each` with what `value` reads from observable objects: once now, and again after
/// every change. Ends when `each` answers false or the task is cancelled.
///
/// Changes made together arrive as one call. A change made while `each` is still at work is
/// seen in the call that follows.
func observing<Value: Sendable>(
    _ value: @escaping @MainActor @Sendable () -> Value,
    _ each: @MainActor (Value) async -> Bool
) async {
    if #available(macOS 26.0, *) {
        for await now in Observations(value) {
            guard await each(now) else { return }
        }
    } else {
        // Before macOS 26 there is no sequence of changes. Each reading asks to be told of the
        // next change, which is announced just before it happens; this task goes on after
        // the code that makes the change has finished, and reads what is there by then.
        while !Task.isCancelled {
            let (changed, change) = AsyncStream<Void>.makeStream()
            let now = withObservationTracking(value) {
                change.yield()
                change.finish()
            }
            guard await each(now) else { return }
            for await _ in changed { break }
        }
    }
}
