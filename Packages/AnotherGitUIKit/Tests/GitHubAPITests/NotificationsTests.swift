import Foundation
import Testing
@testable import GitHubAPI

@Suite struct NotificationsTests {
    /// The `/notifications` shape, with fake data.
    static let page = #"""
    [{"id":"1001","unread":true,"reason":"review_requested","updated_at":"2026-12-01T09:00:00Z","last_read_at":null,
      "subject":{"title":"Add commit graph","url":"https://api.github.com/repos/octo-org/app/pulls/42","latest_comment_url":null,"type":"PullRequest"},
      "repository":{"id":1,"full_name":"octo-org/app","private":true},"url":"https://api.github.com/notifications/threads/1001"},
     {"id":"1002","unread":true,"reason":"mention","updated_at":"2026-12-01T08:00:00Z","last_read_at":null,
      "subject":{"title":"Release checklist","url":null,"type":"Discussion"},
      "repository":{"id":2,"full_name":"octo-org/docs","private":false},"url":"https://api.github.com/notifications/threads/1002"}]
    """#

    @Test func decodesThreadsAndThePollInterval() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, Self.page, headers: ["ETag": #""n1""#, "X-Poll-Interval": "120"], to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let page = try await github.notifications()

        #expect(page.threads.map(\.id) == ["1001", "1002"])
        #expect(page.threads[0].reason == "review_requested")
        #expect(page.threads[0].repository.fullName == "octo-org/app")
        #expect(page.threads[0].updatedAt == Date(timeIntervalSince1970: 1_796_115_600))
        #expect(page.threads[1].subject.url == nil)
        #expect(page.pollInterval == .seconds(120))
        #expect(!page.isNotModified)
    }

    @Test(arguments: [
        ("https://api.github.com/repos/octo-org/app/pulls/42", "https://github.com/octo-org/app/pull/42"),
        ("https://git.example.com/api/v3/repos/octo-org/app/pulls/42", "https://git.example.com/octo-org/app/pull/42"),
        ("https://api.acme.ghe.com/repos/octo-org/app/issues/7", "https://acme.ghe.com/octo-org/app/issues/7"),
    ])
    func linksToTheWebPage(apiURL: String, webURL: String) {
        let thread = NotificationThread(
            id: "1", reason: "review_requested", unread: true, updatedAt: .now,
            subject: .init(title: "t", url: URL(string: apiURL), type: "PullRequest"),
            repository: .init(fullName: "octo-org/app")
        )
        #expect(thread.webURL?.absoluteString == webURL)
    }
}
