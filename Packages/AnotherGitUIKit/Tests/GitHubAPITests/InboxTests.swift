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

    @Test func aPullRequestOpenedByLinkIsLookedUpWithTheInboxFields() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{"repository":{"pullRequest":{"id":"PR_9","number":9,"title":"Fix the graph","url":"https://github.com/octo-org/app/pull/9",
             "isDraft":false,"updatedAt":"2026-11-30T10:00:00Z","repository":{"nameWithOwner":"octo-org/app"},
             "author":{"login":"octo-one","avatarUrl":null},"reviewDecision":"APPROVED","statusCheckRollup":{"state":"FAILURE"},
             "additions":3,"deletions":1,"comments":{"totalCount":2}}}}}
            """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let summary = try await github.pullRequestSummary(repository: "octo-org/app", number: 9)

        #expect(summary.id == "PR_9")
        #expect(summary.title == "Fix the graph")
        #expect(summary.reviewDecision == .approved)
        #expect(summary.checkState == .failure)
        #expect(summary.commentCount == 2)
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let variables = body?["variables"] as? [String: Any]
        #expect(variables?["owner"] as? String == "octo-org")
        #expect(variables?["name"] as? String == "app")
        #expect(variables?["number"] as? Int == 9)
        #expect((body?["query"] as? String)?.contains("statusCheckRollup { state }") == true)
    }

    /// M9: what Up Next ranks by, in the shape checked live on 2026-12-04.
    @Test func decodesWhatUpNextRanksBy() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{"repository":{"pullRequest":{"id":"PR_9","number":9,"title":"Fix the graph","url":"https://github.com/octo-org/app/pull/9",
             "isDraft":false,"createdAt":"2026-11-28T09:00:00Z","updatedAt":"2026-11-30T10:00:00Z",
             "repository":{"nameWithOwner":"octo-org/app","viewerPermission":"MAINTAIN"},
             "author":{"login":"octo-one","avatarUrl":null},"reviewDecision":null,"statusCheckRollup":null,
             "additions":3,"deletions":1,"comments":{"totalCount":2},
             "baseRefName":"main","headRefOid":"abc123","mergeable":"CONFLICTING","mergeStateStatus":"DIRTY",
             "viewerLatestReview":{"state":"COMMENTED","submittedAt":"2026-11-29T12:00:00Z","commit":{"oid":"def456"}},
             "timelineItems":{"nodes":[
               {"createdAt":"2026-11-28T10:00:00Z","requestedReviewer":{"__typename":"Team","slug":"core"}},
               {"createdAt":"2026-11-29T10:00:00Z","requestedReviewer":{"__typename":"User","login":"octo-two"}},
               {"createdAt":"2026-11-29T11:00:00Z","requestedReviewer":null}]}}}}}
            """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let summary = try await github.pullRequestSummary(repository: "octo-org/app", number: 9)

        let date = { (text: String) in try Date(text, strategy: .iso8601) }
        #expect(summary.createdAt == (try date("2026-11-28T09:00:00Z")))
        #expect(summary.baseRefName == "main")
        #expect(summary.headRefOid == "abc123")
        #expect(summary.mergeable == .conflicting)
        #expect(summary.mergeState == .dirty)
        #expect(summary.viewerPermission == .maintain)
        #expect(summary.viewerLatestReview == .init(state: "COMMENTED", submittedAt: try date("2026-11-29T12:00:00Z"), commit: "def456"))
        #expect(summary.reviewRequestEvents == [
            .init(date: try date("2026-11-28T10:00:00Z"), reviewer: "core", isTeam: true),
            .init(date: try date("2026-11-29T10:00:00Z"), reviewer: "octo-two", isTeam: false),
            .init(date: try date("2026-11-29T11:00:00Z"), reviewer: nil, isTeam: false),
        ], "a reviewer deleted since still leaves when someone was asked")
    }

    /// M9 step 2: an app's pull request, such as a coding agent's, says so through the author's type.
    @Test func anAppsPullRequestSaysItsAuthorIsABot() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{"search":{"issueCount":2,"nodes":[
              {"id":"PR_1","number":1,"title":"Fix the parser","url":"https://github.com/o/r/pull/1","isDraft":false,"updatedAt":"2026-11-30T10:00:00Z",
               "repository":{"nameWithOwner":"o/r"},"author":{"__typename":"Bot","login":"copilot-swe-agent","avatarUrl":"https://avatars.githubusercontent.com/in/1143301?v=4"}},
              {"id":"PR_2","number":2,"title":"Tidy","url":"https://github.com/o/r/pull/2","isDraft":false,"updatedAt":"2026-11-30T10:00:00Z",
               "repository":{"nameWithOwner":"o/r"},"author":{"__typename":"User","login":"claude","avatarUrl":null}}
            ]},"rateLimit":{"cost":1,"remaining":4990}}}
            """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let pullRequests = try await github.inbox().inbox[.reviewRequested].pullRequests

        #expect(pullRequests.map(\.author) == ["copilot-swe-agent", "claude"])
        #expect(pullRequests.map(\.authorIsBot) == [true, false])
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        #expect((body?["query"] as? String)?.contains("author { __typename login") == true)
    }

    /// From step 2's review: `reviewDecision` is null wherever reviews aren't required, so what the reviewers said comes
    /// from each one's latest approval or request for changes.
    @Test func whatTheReviewersSaidComesFromEachOnesLatestOpinion() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{"search":{"issueCount":3,"nodes":[
              {"id":"PR_1","number":1,"title":"Changed their mind","url":"https://github.com/o/r/pull/1","isDraft":false,"updatedAt":"2026-11-30T10:00:00Z","repository":{"nameWithOwner":"o/r"},
               "reviewDecision":null,"reviews":{"nodes":[{"state":"APPROVED","author":{"login":"a"}},{"state":"CHANGES_REQUESTED","author":{"login":"b"}},{"state":"APPROVED","author":{"login":"b"}}]}},
              {"id":"PR_2","number":2,"title":"Sent back","url":"https://github.com/o/r/pull/2","isDraft":false,"updatedAt":"2026-11-30T10:00:00Z","repository":{"nameWithOwner":"o/r"},
               "reviewDecision":null,"reviews":{"nodes":[{"state":"APPROVED","author":{"login":"a"}},{"state":"CHANGES_REQUESTED","author":{"login":"b"}}]}},
              {"id":"PR_3","number":3,"title":"Required","url":"https://github.com/o/r/pull/3","isDraft":false,"updatedAt":"2026-11-30T10:00:00Z","repository":{"nameWithOwner":"o/r"},
               "reviewDecision":"REVIEW_REQUIRED","reviews":{"nodes":[{"state":"APPROVED","author":{"login":"a"}}]}}
            ]},"rateLimit":{"cost":1,"remaining":4990}}}
            """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let pullRequests = try await github.inbox().inbox[.reviewRequested].pullRequests

        #expect(pullRequests.map(\.reviewersVerdict) == [.approved, .changesRequested, .approved])
        #expect(pullRequests.map(\.effectiveReviewDecision) == [.approved, .changesRequested, .reviewRequired], "GitHub's decision first")
    }

    /// An inbox saved before M9 has none of Up Next's fields, and still shows at launch.
    @Test func aSnapshotSavedBeforeUpNextStillDecodes() throws {
        let saved = #"{"id":"PR_1","number":1,"title":"Old","url":"https://github.com/o/r/pull/1","isDraft":false,"updatedAt":"2026-11-30T10:00:00Z","repository":"o/r","author":"octo","additions":1,"deletions":0,"commentCount":0}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let summary = try decoder.decode(PullRequestSummary.self, from: Data(saved.utf8))

        #expect(summary.title == "Old")
        #expect(summary.mergeState == nil)
        #expect(summary.reviewRequestEvents == nil)
    }

    /// M9's replies: pull requests no section lists are read in one query, with names as variables.
    @Test func repliedToPullRequestsAreReadInOneQueryKeepingTheOpenOnes() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{
              "p0":{"pullRequest":{"state":"OPEN","id":"PR_3","number":3,"title":"Open","url":"https://github.com/octo-org/app/pull/3","isDraft":true,"updatedAt":"2026-11-30T10:00:00Z","repository":{"nameWithOwner":"octo-org/app"}}},
              "p1":{"pullRequest":{"state":"MERGED","id":"PR_4","number":4,"title":"Merged","url":"https://github.com/octo-org/app/pull/4","isDraft":false,"updatedAt":"2026-11-30T10:00:00Z","repository":{"nameWithOwner":"octo-org/app"}}},
              "p2":null},
             "errors":[{"type":"NOT_FOUND","path":["p2"],"message":"Could not resolve to a Repository with the name 'octo-org/gone'."}]}
            """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let found = try await github.openPullRequestSummaries([
            PullRequestReference(repository: "octo-org/app", number: 3),
            PullRequestReference(repository: "octo-org/app", number: 4),
            PullRequestReference(repository: "octo-org/gone", number: 1),
        ])

        #expect(found.map(\.id) == ["PR_3"], "drafts are open; merged and missing ones aren't")
        #expect(transport.requests.count == 1)
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let query = try #require(body?["query"] as? String)
        #expect(!query.contains("octo-org"), "names never become part of the query")
        let variables = body?["variables"] as? [String: Any]
        #expect(variables?["o2"] as? String == "octo-org")
        #expect(variables?["n2"] as? String == "gone")
        #expect(variables?["p1"] as? Int == 4)
    }

    @Test func aPullRequestThatIsntThereIsAnError() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"{"data":{"repository":null},"errors":[{"type":"NOT_FOUND","path":["repository"],"message":"Could not resolve to a Repository with the name 'octo-org/gone'."}]}"#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        await #expect(throws: GitHubError.self) {
            try await github.pullRequestSummary(repository: "octo-org/gone", number: 1)
        }
    }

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
