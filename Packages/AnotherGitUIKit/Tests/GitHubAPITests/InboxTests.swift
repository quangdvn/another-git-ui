import Foundation
import Testing
@testable import GitHubAPI

@Suite struct InboxTests {
    /// Per-section responses in the real shape (checked live on 2026-12-01), with fake data.
    static let responses: [String: String] = [
        "review-requested:@me": #"""
        {"data":{"search":{"issueCount":2,"nodes":[
          {"id":"PR_1","number":42,"title":"Add commit graph","url":"https://github.com/octo-org/app/pull/42","isDraft":false,
           "updatedAt":"2026-11-30T10:00:00Z","repository":{"nameWithOwner":"octo-org/app"},
           "author":{"login":"octo-one","avatarUrl":"https://avatars.githubusercontent.com/u/1?s=64"},
           "reviewDecision":"REVIEW_REQUIRED","statusCheckRollup":{"state":"SUCCESS"},"additions":120,"deletions":8,"comments":{"totalCount":3}},
          {"id":"PR_2","number":7,"title":"Refactor parser","url":"https://github.com/octo-org/lib/pull/7","isDraft":true,
           "updatedAt":"2026-11-29T08:30:00Z","repository":{"nameWithOwner":"octo-org/lib"},"author":null,
           "reviewDecision":null,"statusCheckRollup":null,"additions":5,"deletions":50,"comments":{"totalCount":0}}
        ]},"rateLimit":{"cost":1,"remaining":4993}}}
        """#,
        "author:@me": #"{"data":{"search":{"issueCount":0,"nodes":[]},"rateLimit":{"cost":1,"remaining":4992}}}"#,
        "assignee:@me": #"{"data":{"search":{"issueCount":1,"nodes":[{}]},"rateLimit":{"cost":1,"remaining":4990}}}"#,
        "mentions:@me": #"{"data":{"search":{"issueCount":0,"nodes":[]},"rateLimit":{"cost":1,"remaining":4991}}}"#,
    ]

    @Test func fetchesEverySectionConcurrentlyAndCombinesThem() async throws {
        let transport = FakeHTTPTransport { request in
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            let variables = body?["variables"] as? [String: Any]
            let query = variables?["query"] as? String ?? ""
            #expect(query.hasPrefix("is:pr is:open archived:false sort:updated-desc "))
            #expect(variables?["first"] as? Int == 50)
            let response = Self.responses.first { query.hasSuffix($0.key) }?.value ?? #"{"data":null,"errors":[{"message":"unknown"}]}"#
            return HTTPURLResponse.reply(200, response, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let result = try await github.inbox()

        #expect(transport.requests.count == 4)
        let reviews = result.inbox[.reviewRequested]
        #expect(reviews.totalCount == 2)
        #expect(reviews.pullRequests.map(\.number) == [42, 7])
        #expect(reviews.pullRequests[0].reviewDecision == .reviewRequired)
        #expect(reviews.pullRequests[0].checkState == .success)
        #expect(reviews.pullRequests[0].repository == "octo-org/app")
        #expect(reviews.pullRequests[1].author == nil)
        #expect(reviews.pullRequests[1].reviewDecision == nil)
        #expect(reviews.pullRequests[1].checkState == nil)
        #expect(reviews.pullRequests[1].isDraft)
        #expect(result.inbox[.assigned].totalCount == 1)
        #expect(result.inbox[.assigned].pullRequests.isEmpty)
        #expect(result.cost == 4)
        #expect(result.remaining == 4990)
    }
}
