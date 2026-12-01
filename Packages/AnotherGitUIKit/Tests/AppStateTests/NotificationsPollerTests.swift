import Foundation
import GitHubAPI
import Synchronization
import Testing
@testable import AppState

@Suite struct NotificationsPollerTests {
    static func thread(_ id: String, _ reason: String = "review_requested", updated: TimeInterval) -> NotificationThread {
        NotificationThread(
            id: id, reason: reason, unread: true, updatedAt: Date(timeIntervalSince1970: updated),
            subject: .init(title: "PR \(id)", url: nil, type: "PullRequest"), repository: .init(fullName: "octo-org/app")
        )
    }

    @Test func reportsOnlyReviewRequestsThatAreNewSinceTheLastPoll() async throws {
        let pages = Mutex<[NotificationsPage]>([
            NotificationsPage(threads: [Self.thread("1", updated: 100)], pollInterval: .seconds(60), isNotModified: false),
            NotificationsPage(threads: [Self.thread("1", updated: 100)], pollInterval: .seconds(60), isNotModified: true),
            NotificationsPage(threads: [Self.thread("1", updated: 100), Self.thread("2", updated: 200), Self.thread("3", "mention", updated: 200)], pollInterval: .seconds(90), isNotModified: false),
            NotificationsPage(threads: [Self.thread("1", updated: 300), Self.thread("2", updated: 200)], pollInterval: .seconds(30), isNotModified: false),
        ])
        let poller = NotificationsPoller {
            pages.withLock { $0.removeFirst() }
        }

        let baseline = try await poller.poll()
        #expect(baseline.newReviewRequests.isEmpty)

        let unchanged = try await poller.poll()
        #expect(unchanged.newReviewRequests.isEmpty)
        #expect(unchanged.isNotModified)

        let arrived = try await poller.poll()
        #expect(arrived.newReviewRequests.map(\.id) == ["2"])
        #expect(arrived.interval == .seconds(90))

        let rerequested = try await poller.poll()
        #expect(rerequested.newReviewRequests.map(\.id) == ["1"])
        #expect(rerequested.interval == .seconds(60))
    }
}
