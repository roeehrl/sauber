import Foundation
import Synchronization
import UserNotifications

/// Posts the weekly scan's notification.
public enum UserNotifier {
    /// How a notice reached the user, or why it did not.
    public enum Delivery: Sendable, Equatable {
        /// Posted through Notification Centre under Sauber's own name.
        case notificationCenter
        /// Posted by `osascript`, which shows it under Script Editor's name.
        case script
        case notPosted(String)
    }

    /// What Notification Centre did with a notice.
    enum CentreAnswer: Sendable, Equatable {
        case posted
        /// The user has turned Sauber's notifications off.
        case refused
        /// It did not answer in time, or would not take the notice.
        case unavailable
    }

    /// Shows `notice` to the user. Notification Centre takes it when this program is the
    /// app's own, which is how the weekly scan runs. Where it cannot, `osascript display
    /// notification` stands in. A user who turned Sauber's notifications off gets none, also
    /// not in another program's name.
    ///
    /// Never posts in the demo or from a stand-in system (tests).
    @discardableResult
    public static func post(_ notice: ScheduledNotice, env: SystemEnvironment) async -> Delivery {
        guard !env.isDemo else { return .notPosted("the demo posts nothing") }
        guard env.isRealRoot else { return .notPosted("not the real system") }
        return await deliver(
            centre: { canUseNotificationCenter ? await postThroughNotificationCenter(notice) : .unavailable },
            script: { await postThroughScript(notice, env: env) })
    }

    /// Notification Centre first; the script only when there was no answer from it.
    static func deliver(
        centre: @Sendable () async -> CentreAnswer, script: @Sendable () async -> Delivery
    ) async -> Delivery {
        switch await centre() {
        case .posted: .notificationCenter
        case .refused: .notPosted("Sauber's notifications are turned off in System Settings")
        case .unavailable: await script()
        }
    }

    /// Has macOS ask the user whether Sauber may send notifications, if it has not asked yet.
    /// Returns at once. Does nothing outside the app, in the demo or on a stand-in system.
    public static func askPermission(env: SystemEnvironment) {
        guard !env.isDemo, env.isRealRoot, canUseNotificationCenter else { return }
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) }
    }

    /// Notification Centre identifies the sender by its bundle. A bare command-line program
    /// has none, and asking for the centre without one stops the program, so check first.
    static var canUseNotificationCenter: Bool {
        Bundle.main.bundleIdentifier == AppInfo.bundleID && Bundle.main.bundleURL.pathExtension == "app"
    }

    /// How long Notification Centre gets to answer. The first time it is asked it puts a
    /// question to the user and answers when they do. Nobody may be there, and the weekly
    /// scan must still end.
    static let notificationCenterPatience: Duration = .seconds(20)

    private static func postThroughNotificationCenter(_ notice: ScheduledNotice) async -> CentreAnswer {
        await answer(within: notificationCenterPatience, otherwise: .unavailable) {
            let center = UNUserNotificationCenter.current()
            if await center.notificationSettings().authorizationStatus == .denied { return .refused }
            do {
                guard try await center.requestAuthorization(options: [.alert]) else { return .refused }
                let content = UNMutableNotificationContent()
                content.title = notice.title
                content.body = notice.body
                // One identifier: a new weekly notice replaces the one from the week before.
                try await center.add(UNNotificationRequest(identifier: "scheduled-scan", content: content, trigger: nil))
                return .posted
            } catch {
                return .unavailable
            }
        }
    }

    /// The result of `work`, or `fallback` if it has not come within `limit`. The work is
    /// not waited for after that: it may be stuck in a call that never returns.
    static func answer<Value: Sendable>(
        within limit: Duration, otherwise fallback: Value, _ work: @escaping @Sendable () async -> Value
    ) async -> Value {
        let once = FirstAnswer<Value>()
        return await withCheckedContinuation { continuation in
            once.wait(continuation)
            Task { once.give(await work()) }
            Task {
                try? await Task.sleep(for: limit)
                once.give(fallback)
            }
        }
    }

    /// The script takes the two texts as arguments, so nothing in them is ever read as
    /// AppleScript.
    static let script = [
        "on run argv",
        "display notification (item 2 of argv) with title (item 1 of argv)",
        "end run",
    ]

    /// "--" ends osascript's own options, so a title that starts with "-" (a disk can be
    /// named anything) is not taken for one.
    static func scriptArguments(_ notice: ScheduledNotice) -> [String] {
        script.flatMap { ["-e", $0] } + ["--", notice.title, notice.body]
    }

    private static func postThroughScript(_ notice: ScheduledNotice, env: SystemEnvironment) async -> Delivery {
        guard let osascript = env.tool("osascript") else { return .notPosted("osascript is not installed") }
        let arguments = scriptArguments(notice)
        do {
            let result = try await ProcessRunner.run(osascript, arguments, timeout: 15)
            return result.ok ? .script : .notPosted(result.errorText.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return .notPosted("\(error)")
        }
    }
}

/// Hands the first value it is given to whoever is waiting, and drops the ones after it.
private final class FirstAnswer<Value: Sendable>: Sendable {
    private struct State {
        var waiting: CheckedContinuation<Value, Never>?
        var answered = false
    }

    private let state = Mutex(State())

    func wait(_ continuation: CheckedContinuation<Value, Never>) {
        state.withLock { $0.waiting = continuation }
    }

    func give(_ value: Value) {
        let waiting = state.withLock { s -> CheckedContinuation<Value, Never>? in
            guard !s.answered else { return nil }
            s.answered = true
            defer { s.waiting = nil }
            return s.waiting
        }
        waiting?.resume(returning: value)
    }
}
