import Foundation
import Testing
@testable import GitHubAPI

@Suite struct PullRequestDetailTests {
    /// The shape of a real detail response (checked live on 2026-12-01), with fake data.
    static let response = #"""
    {"data":{"repository":{"pullRequest":{
      "id":"PR_1","number":42,"title":"Add commit graph","url":"https://github.com/octo-org/app/pull/42","state":"OPEN","isDraft":false,
      "createdAt":"2026-11-28T10:00:00Z","updatedAt":"2026-11-30T10:00:00Z",
      "author":{"login":"octo-one","avatarUrl":"https://avatars.githubusercontent.com/u/1?s=64"},
      "baseRefName":"main","headRefName":"feat/graph","headRefOid":"4bd4cb52ffe8b0a3f1d7e3c2b1a0918273645546372819a0b1c2d3e4f5a6b7c8",
      "mergeable":"MERGEABLE","mergeStateStatus":"BLOCKED","reviewDecision":"CHANGES_REQUESTED","viewerDidAuthor":false,
      "viewerCanUpdate":true,"viewerCanEnableAutoMerge":true,"viewerCanDisableAutoMerge":false,"viewerCanMergeAsAdmin":false,"autoMergeRequest":null,
      "repository":{"mergeCommitAllowed":false,"squashMergeAllowed":true,"rebaseMergeAllowed":true,"autoMergeAllowed":true,"viewerDefaultMergeMethod":"REBASE","viewerPermission":"READ"},"additions":120,"deletions":8,"changedFiles":3,
      "bodyHTML":"<p>Adds the <code>Canvas</code> graph.</p>",
      "reviewRequests":{"nodes":[{"requestedReviewer":{"__typename":"Team","name":"core"}},{"requestedReviewer":{"__typename":"User","login":"octo-two"}}]},
      "latestReviews":{"nodes":[{"author":{"login":"octo-three"},"state":"CHANGES_REQUESTED","submittedAt":"2026-11-29T12:00:00Z"}]},
      "files":{"totalCount":3,"nodes":[
        {"path":"Sources/Graph.swift","additions":100,"deletions":0,"changeType":"ADDED","viewerViewedState":"VIEWED"},
        {"path":"Sources/Old.swift","additions":0,"deletions":8,"changeType":"DELETED","viewerViewedState":"UNVIEWED"},
        {"path":"README.md","additions":20,"deletions":0,"changeType":"MODIFIED","viewerViewedState":"DISMISSED"}]},
      "reviewThreads":{"totalCount":2,"nodes":[
        {"id":"T_1","isResolved":false,"isOutdated":false,"path":"Sources/Graph.swift","line":12,"startLine":10,"diffSide":"LEFT","viewerCanResolve":true,"viewerCanReply":true,
         "comments":{"nodes":[{"id":"C_1","author":{"login":"octo-three","avatarUrl":null},"body":"Use `Canvas` here?","bodyHTML":"<p>Use <code>Canvas</code> here?</p>","createdAt":"2026-11-29T12:00:00Z"}]}},
        {"id":"T_2","isResolved":true,"isOutdated":true,"path":"Sources/Old.swift","line":null,"startLine":null,"viewerCanResolve":true,"viewerCanReply":true,
         "comments":{"nodes":[]}}]},
      "reviews":{"nodes":[{"id":"PRR_pending","comments":{"totalCount":2}}]},
      "statusCheckRollup":{"state":"FAILURE","contexts":{"nodes":[
        {"__typename":"CheckRun","name":"build","status":"COMPLETED","conclusion":"SUCCESS","detailsUrl":"https://github.com/octo-org/app/actions/runs/1/job/11","databaseId":11,"checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":7}}},
        {"__typename":"CheckRun","name":"test","status":"COMPLETED","conclusion":"FAILURE","detailsUrl":null,"databaseId":12,"checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":7}}},
        {"__typename":"CheckRun","name":"lint","status":"IN_PROGRESS","conclusion":null,"detailsUrl":null,"databaseId":13,"checkSuite":{"app":{"slug":"github-actions"},"workflowRun":{"databaseId":7}}},
        {"__typename":"StatusContext","context":"ci/legacy","state":"PENDING","targetUrl":"https://ci.example.com/1"},
        {"__typename":"CheckRun","name":"GitGuardian Security Checks","status":"COMPLETED","conclusion":"SUCCESS","detailsUrl":"https://dashboard.gitguardian.com","databaseId":21,"checkSuite":{"app":{"slug":"gitguardian"},"workflowRun":null}}]}}
    }},"rateLimit":{"cost":1,"remaining":4990}}}
    """#

    func client(_ body: String) -> (GitHubClient, FakeHTTPTransport) {
        let transport = FakeHTTPTransport { request in HTTPURLResponse.reply(200, body, to: request) }
        return (GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }, transport)
    }

    @Test func decodesHeaderFilesThreadsAndChecks() async throws {
        let (github, transport) = client(Self.response)
        let detail = try await github.pullRequest(repository: "octo-org/app", number: 42)

        #expect(detail.state == .open)
        #expect(detail.mergeable == .mergeable)
        #expect(detail.reviewDecision == .changesRequested)
        #expect(detail.headOid.count == 64)
        #expect(detail.mergeStateStatus == "BLOCKED")
        #expect(detail.allowedMergeMethods == [.squash, .rebase])
        #expect(detail.defaultMergeMethod == .rebase)
        #expect(detail.autoMergeAllowed && !detail.autoMergeEnabled && detail.viewerCanUpdate)
        // An author can edit their pull request on a repository they only read, but not merge it.
        #expect(detail.viewerPermission == "READ" && !detail.viewerCanMerge && !detail.viewerCanMergeAsAdmin)
        #expect(!detail.canMergeNow)
        var admin = detail
        admin.viewerPermission = "ADMIN"
        admin.viewerCanMergeAsAdmin = true
        #expect(admin.viewerCanMerge && admin.canMergeNow)
        admin.mergeStateStatus = "DIRTY"
        #expect(!admin.canMergeNow)
        #expect(detail.requestedReviewers == ["core", "octo-two"])
        #expect(detail.latestReviews.map(\.state) == ["CHANGES_REQUESTED"])
        #expect(detail.files.map(\.isViewed) == [true, false, false])
        #expect(detail.fileCount == 3)
        #expect(detail.threads.map(\.line) == [12, nil])
        #expect(detail.threads.map(\.side) == ["LEFT", "RIGHT"])
        #expect(detail.pendingReviewID == "PRR_pending")
        #expect(detail.pendingCommentCount == 2)
        #expect(detail.threads[0].comments.first?.body == "Use `Canvas` here?")
        #expect(detail.checks.map(\.outcome) == [.success, .failure, .pending, .pending, .success])
        #expect(detail.checks.map(\.name) == ["build", "test", "lint", "ci/legacy", "GitGuardian Security Checks"])
        #expect(detail.checks[0].jobID == 11)
        #expect(detail.checks[0].workflowRunID == 7)
        // Another app's check run isn't an Actions job, so it has no log here (BF-19).
        #expect(detail.checks[4].jobID == nil)
        #expect(detail.checks[4].workflowRunID == nil)
        #expect(detail.checkState == .failure)

        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let variables = body?["variables"] as? [String: Any]
        #expect(variables?["owner"] as? String == "octo-org")
        #expect(variables?["name"] as? String == "app")
        #expect(variables?["number"] as? Int == 42)
    }

    @Test func missingPullRequestIsAnError() async {
        let (github, _) = client(#"{"data":{"repository":{"pullRequest":null}},"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a PullRequest with the number of 9."}]}"#)
        await #expect(throws: GitHubError.graphQL([GraphQLError(message: "Could not resolve to a PullRequest with the number of 9.", type: "NOT_FOUND")])) {
            try await github.pullRequest(repository: "octo-org/app", number: 9)
        }
        await #expect(throws: GitHubError.self) {
            try await github.pullRequest(repository: "not-a-repo", number: 1)
        }
    }
}
