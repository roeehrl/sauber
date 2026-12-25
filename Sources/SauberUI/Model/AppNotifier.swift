import Foundation
import SauberCore
@preconcurrency import UserNotifications

/// Posts the app's own notifications. Tests put a stand-in here.
nonisolated struct AppNotifier: Sendable {
    /// Asks macOS to let Sauber post notifications. macOS puts the question to the user once.
    var ask: @Sendable () async -> Void
    /// Posts a notice. False when it did not reach Notification Centre.
    var post: @Sendable (ScheduledNotice) async -> Bool

    /// Says nothing and asks nothing.
    static let silent = AppNotifier(ask: {}, post: { _ in false })

    /// Notification Centre, but only for the real app on the real Mac. Asking for the centre
    /// from a program without a bundle ends the program, and the demo, a screenshot and a
    /// test have nothing to tell anyone.
    static func standard(for context: AppContext) -> AppNotifier {
        guard !context.isDemo, context.env.isRealRoot, Bundle.main.bundleIdentifier == AppInfo.bundleID,
              Bundle.main.bundleURL.pathExtension == "app"
        else { return .silent }
        return AppNotifier(
            ask: { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) },
            post: { notice in
                let center = UNUserNotificationCenter.current()
                center.delegate = NoticePresenter.shared
                do {
                    guard try await center.requestAuthorization(options: [.alert]) else { return false }
                    let content = UNMutableNotificationContent()
                    content.title = notice.title
                    content.body = notice.body
                    // One identifier: a new warning takes the place of the one before.
                    try await center.add(UNNotificationRequest(identifier: "low-space", content: content, trigger: nil))
                    return true
                } catch {
                    return false
                }
            })
    }
}

/// Shows a notice also while Sauber itself is in front. Without this macOS keeps it back.
private nonisolated final class NoticePresenter: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NoticePresenter()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }
}
