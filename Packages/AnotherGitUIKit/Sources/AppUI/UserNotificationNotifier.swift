import AppKit
import AppState
import GitHubAPI
import UserNotifications

/// Local notifications for new review requests; clicking one opens the pull request.
public final class UserNotificationNotifier: NSObject, ReviewRequestNotifier, UNUserNotificationCenterDelegate {
    /// Create it at launch: a notification clicked while the app is closed is delivered to this delegate.
    public override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    public func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    public func post(_ threads: [NotificationThread]) async {
        for thread in threads {
            let content = UNMutableNotificationContent()
            content.title = "Review requested"
            content.subtitle = thread.repository.fullName
            content.body = thread.subject.title
            content.sound = .default
            if let url = thread.webURL {
                content.userInfo = ["url": url.absoluteString]
            }
            let request = UNNotificationRequest(
                identifier: "review-\(thread.id)-\(Int(thread.updatedAt.timeIntervalSince1970))",
                content: content,
                trigger: nil
            )
            do {
                try await UNUserNotificationCenter.current().add(request)
            } catch {
                uiLog.error("notification not shown: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let link = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: link) else {
            return
        }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }

    /// Show the banner even while the app is in front.
    public nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
