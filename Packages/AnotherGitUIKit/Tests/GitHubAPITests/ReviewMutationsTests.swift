import Foundation
import Testing
@testable import GitHubAPI

@Suite struct ReviewMutationsTests {
    struct Sent: Sendable {
        var query: String
        var variables: [String: String]
    }

    /// Answers every mutation with `reply` and decodes what was sent.
    func client(_ reply: String = #"{"data":{"ok":{"id":"1"}}}"#) -> (GitHubClient, FakeHTTPTransport) {
        let transport = FakeHTTPTransport { request in HTTPURLResponse.reply(200, reply, to: request) }
        return (GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }, transport)
    }

    func sent(_ transport: FakeHTTPTransport) throws -> (query: String, variables: [String: Any]) {
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.last?.httpBody)) as? [String: Any]
        return (body?["query"] as? String ?? "", body?["variables"] as? [String: Any] ?? [:])
    }

    @Test func replyJoinsThePendingReviewWhenThereIsOne() async throws {
        let (github, transport) = client()
        try await github.replyToThread("T_1", body: "Looks good", pendingReviewID: "R_1")
        var (query, variables) = try sent(transport)
        #expect(query.contains("addPullRequestReviewThreadReply"))
        #expect(variables["thread"] as? String == "T_1")
        #expect(variables["review"] as? String == "R_1")

        try await github.replyToThread("T_1", body: "Looks good", pendingReviewID: nil)
        (query, variables) = try sent(transport)
        #expect(variables["review"] is NSNull)
    }

    @Test func resolveAndViewedPickTheMatchingMutation() async throws {
        let (github, transport) = client()
        try await github.setThreadResolved("T_1", true)
        #expect(try sent(transport).query.contains("resolveReviewThread(input"))
        try await github.setThreadResolved("T_1", false)
        #expect(try sent(transport).query.contains("unresolveReviewThread(input"))
        try await github.setFileViewed(pullRequestID: "PR_1", path: "README.md", true)
        #expect(try sent(transport).query.contains("markFileAsViewed(input"))
        try await github.setFileViewed(pullRequestID: "PR_1", path: "README.md", false)
        let last = try sent(transport)
        #expect(last.query.contains("unmarkFileAsViewed(input"))
        #expect(last.variables["path"] as? String == "README.md")
    }

    @Test func aMutationErrorThrowsEvenWithData() async {
        let (github, _) = client(#"{"data":{"resolveReviewThread":null},"errors":[{"type":"FORBIDDEN","message":"Resource not accessible by integration"}]}"#)
        await #expect(throws: GitHubError.graphQL([GraphQLError(message: "Resource not accessible by integration", type: "FORBIDDEN")])) {
            try await github.setThreadResolved("T_1", true)
        }
    }

    @Test func pendingReviewLifecycle() async throws {
        let (github, transport) = client(#"{"data":{"addPullRequestReview":{"pullRequestReview":{"id":"PRR_9"}}}}"#)
        #expect(try await github.startReview(pullRequestID: "PR_1") == "PRR_9")

        try await github.addReviewComment(reviewID: "PRR_9", path: "a.swift", line: 12, side: "RIGHT", body: "Nit")
        var (query, variables) = try sent(transport)
        #expect(query.contains("addPullRequestReviewThread"))
        #expect(variables["line"] as? Int == 12)
        #expect(variables["startLine"] is NSNull)
        #expect(variables["startSide"] is NSNull)

        try await github.addReviewComment(reviewID: "PRR_9", path: "a.swift", line: 14, side: "LEFT", startLine: 10, body: "Range")
        (_, variables) = try sent(transport)
        #expect(variables["startLine"] as? Int == 10)
        #expect(variables["startSide"] as? String == "LEFT")

        try await github.submitReview(pullRequestID: "PR_1", pendingReviewID: "PRR_9", event: .comment, body: "")
        (query, variables) = try sent(transport)
        #expect(query.contains("submitPullRequestReview"))
        #expect(variables["event"] as? String == "COMMENT")
        #expect(variables["body"] is NSNull)

        try await github.submitReview(pullRequestID: "PR_1", pendingReviewID: nil, event: .approve, body: "LGTM")
        (query, variables) = try sent(transport)
        #expect(query.contains("addPullRequestReview(input: {pullRequestId: $pullRequest, event: $event"))
        #expect(variables["event"] as? String == "APPROVE")

        try await github.deleteReview(reviewID: "PRR_9")
        #expect(try sent(transport).query.contains("deletePullRequestReview"))
    }

    @Test func suggestionsAreFencedBlocks() {
        #expect(Suggestion.block(["let x = 1", "let y = 2"]) == "```suggestion\nlet x = 1\nlet y = 2\n```")
    }
}
