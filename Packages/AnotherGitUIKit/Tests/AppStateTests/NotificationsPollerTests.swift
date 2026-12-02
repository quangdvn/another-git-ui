import Foundation
import GitHubAPI
import Synchronization
import Testing
@testable import AppState

@Suite struct NotificationsPollerTests {
    static func thread(_ id: String, _ reason: String = "review_requested", type: String = "PullRequest", updated: TimeInterval) -> NotificationThread {
        NotificationThread(
            id: id, reason: reason, unread: true, updatedAt: Date(timeIntervalSince1970: updated),
            subject: .init(title: "PR \(id)", url: URL(string: "https://api.github.com/repos/octo-org/app/pulls/\(id)"), type: type),
            repository: .init(fullName: "octo-org/app")
        )
    }

    /// A review request on a pull request that also mentions or assigns the user arrives with that higher reason.
    @Test func reportsPullRequestThreadsThatMayBeNewReviewRequests() async throws {
        let pages = Mutex<[NotificationsPage]>([
            NotificationsPage(threads: [Self.thread("1", updated: 100)], pollInterval: .seconds(60), isNotModified: false),
            NotificationsPage(threads: [Self.thread("1", updated: 100)], pollInterval: .seconds(60), isNotModified: true),
            NotificationsPage(threads: [
                Self.thread("1", updated: 100), Self.thread("2", updated: 200), Self.thread("3", "mention", updated: 200),
                Self.thread("4", "team_mention", updated: 200), Self.thread("5", "assign", updated: 200),
                Self.thread("6", "comment", updated: 200), Self.thread("7", "mention", type: "Issue", updated: 200),
            ], pollInterval: .seconds(90), isNotModified: false),
            NotificationsPage(threads: [Self.thread("1", updated: 300), Self.thread("2", updated: 200)], pollInterval: .seconds(30), isNotModified: false),
        ])
        let poller = NotificationsPoller {
            pages.withLock { $0.removeFirst() }
        }

        let baseline = try await poller.poll()
        #expect(baseline.candidates.isEmpty)

        let unchanged = try await poller.poll()
        #expect(unchanged.candidates.isEmpty)
        #expect(unchanged.isNotModified)

        let arrived = try await poller.poll()
        #expect(arrived.candidates.map(\.id) == ["2", "3", "4", "5"])
        #expect(arrived.interval == .seconds(90))

        let rerequested = try await poller.poll()
        #expect(rerequested.candidates.map(\.id) == ["1"])
        #expect(rerequested.interval == .seconds(60))
    }

    @Test func onlyPullRequestsUnderReviewRequestedBecomeBanners() {
        let requested = PullRequestSummary(
            id: "PR_6", number: 6, title: "Fix", url: URL(string: "https://github.com/octo-org/app/pull/6")!, isDraft: false,
            updatedAt: Date(), repository: "Octo-Org/App", author: "octo-two", authorAvatarURL: nil, reviewDecision: nil,
            checkState: nil, additions: 1, deletions: 0, commentCount: 0
        )
        let candidates = [Self.thread("5", "mention", updated: 1), Self.thread("6", "mention", updated: 1)]
        let banners = NotificationsPoller.reviewRequests(candidates, in: .init(totalCount: 1, pullRequests: [requested]))
        #expect(banners.map(\.id) == ["6"])
    }
}
