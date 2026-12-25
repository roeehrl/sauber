import Foundation
import UserNotifications

/// Posts a notification from the command line.
public enum UserNotifier {
    /// How a notice reached the user, or why it did not.
    public enum Delivery: Sendable, Equatable {
        /// Posted through Notification Centre under Sauber's own name.
        case notificationCenter
        /// Posted by `osascript`, which shows it under Script Editor's name.
        case script
        case notPosted(String)
    }

    /// Shows `notice` to the user. Tries Notification Centre first, which only works when
    /// this program runs inside the app's bundle and the user allows Sauber's notifications,
    /// and falls back to `osascript display notification`.
    ///
    /// Never posts in the demo or from a stand-in system (tests).
    @discardableResult
    public static func post(_ notice: ScheduledNotice, env: SystemEnvironment) async -> Delivery {
        guard !env.isDemo else { return .notPosted("the demo posts nothing") }
        guard env.isRealRoot else { return .notPosted("not the real system") }
        if canUseNotificationCenter, await postThroughNotificationCenter(notice) {
            return .notificationCenter
        }
        return await postThroughScript(notice, env: env)
    }

    /// Notification Centre identifies the sender by its bundle. A bare command-line program
    /// has none, and asking for the centre without one stops the program, so check first.
    static var canUseNotificationCenter: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return !id.isEmpty && Bundle.main.bundleURL.pathExtension == "app"
    }

    private static func postThroughNotificationCenter(_ notice: ScheduledNotice) async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert]) else { return false }
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.body
            // One identifier: a new weekly notice replaces the one from the week before.
            try await center.add(UNNotificationRequest(identifier: "scheduled-scan", content: content, trigger: nil))
            return true
        } catch {
            return false
        }
    }

    /// The script takes the two texts as arguments, so nothing in them is ever read as
    /// AppleScript.
    static let script = [
        "on run argv",
        "display notification (item 2 of argv) with title (item 1 of argv)",
        "end run",
    ]

    private static func postThroughScript(_ notice: ScheduledNotice, env: SystemEnvironment) async -> Delivery {
        guard let osascript = env.tool("osascript") else { return .notPosted("osascript is not installed") }
        let arguments = script.flatMap { ["-e", $0] } + [notice.title, notice.body]
        do {
            let result = try await ProcessRunner.run(osascript, arguments, timeout: 15)
            return result.ok ? .script : .notPosted(result.errorText.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            return .notPosted("\(error)")
        }
    }
}
