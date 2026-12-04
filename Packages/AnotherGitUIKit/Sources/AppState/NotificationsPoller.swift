import Foundation
import GitHubAPI

/// Shows local notifications for new review requests. The app provides the real one (UserNotifications).
public protocol ReviewRequestNotifier: Sendable {
    func requestPermission() async -> Bool
    func post(_ threads: [NotificationThread]) async
}

/// Finds pull-request notifications that may be new review requests: new, or newly updated, since the previous poll
/// of `/notifications`. Since 2026-12-01 github.com gives each thread one reason by priority (mention, team mention,
/// assign, then review requested), so a review request can arrive under any of those.
public actor NotificationsPoller {
    /// Reasons a review request can be filed under.
    static let candidateReasons: Set<String> = ["review_requested", "mention", "team_mention", "assign"]

    public struct Result: Sendable {
        /// Check these against the inbox's Review requested section before telling the user; see `reviewRequests(_:in:)`.
        public var candidates: [NotificationThread]
        /// Every unread thread the poll read, for Up Next's replies.
        public var threads: [NotificationThread]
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
        let reviews = page.threads.filter { $0.subject.type == "PullRequest" && Self.candidateReasons.contains($0.reason) }
        let new = seen.map { seen in
            reviews.filter { thread in seen[thread.id].map { thread.updatedAt > $0 } ?? true }
        } ?? []
        var updated = seen ?? [:]
        for thread in reviews {
            updated[thread.id] = thread.updatedAt
        }
        seen = updated
        return Result(candidates: new, threads: page.threads, interval: max(.seconds(60), page.pollInterval), isNotModified: page.isNotModified)
    }

    /// The candidates whose pull request is in the Review requested section, so a plain mention doesn't pose as a
    /// review request.
    public static func reviewRequests(_ candidates: [NotificationThread], in section: Inbox.Section) -> [NotificationThread] {
        let requested = Set(section.pullRequests.map { "\($0.repository.lowercased())#\($0.number)" })
        return candidates.filter { thread in
            thread.pullRequestNumber.map { requested.contains("\(thread.repository.fullName.lowercased())#\($0)") } ?? false
        }
    }
}
