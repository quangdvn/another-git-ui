import Foundation
import GitHubAPI

/// Shows local notifications for new review requests. The app provides the real one (UserNotifications).
public protocol ReviewRequestNotifier: Sendable {
    func requestPermission() async -> Bool
    func post(_ threads: [NotificationThread]) async
}

/// Finds review requests that are new, or newly updated, since the previous poll of `/notifications`.
public actor NotificationsPoller {
    public struct Result: Sendable {
        public var newReviewRequests: [NotificationThread]
        /// When to poll next: at least 60 s and never faster than GitHub's `X-Poll-Interval`.
        public var interval: Duration
        public var isNotModified: Bool
    }

    private let fetch: @Sendable () async throws -> NotificationsPage
    /// Thread ID → last update seen. Nil until the first poll, which only records what's already there.
    private var seen: [String: Date]?

    public init(fetch: @escaping @Sendable () async throws -> NotificationsPage) {
        self.fetch = fetch
    }

    public func poll() async throws -> Result {
        let page = try await fetch()
        let reviews = page.threads.filter { $0.reason == "review_requested" }
        let new = seen.map { seen in
            reviews.filter { thread in seen[thread.id].map { thread.updatedAt > $0 } ?? true }
        } ?? []
        var updated = seen ?? [:]
        for thread in reviews {
            updated[thread.id] = thread.updatedAt
        }
        seen = updated
        return Result(newReviewRequests: new, interval: max(.seconds(60), page.pollInterval), isNotModified: page.isNotModified)
    }
}
