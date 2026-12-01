import Foundation

/// Review-thread and viewed-file mutations. Each one needs write access to the repository.
extension GitHubClient {
    /// Replies to a thread. With a pending review, the reply joins it and posts when the review is submitted.
    public func replyToThread(_ threadID: String, body: String, pendingReviewID: String?) async throws {
        try await mutate("""
        mutation($thread: ID!, $body: String!, $review: ID) {
          addPullRequestReviewThreadReply(input: {pullRequestReviewThreadId: $thread, body: $body, pullRequestReviewId: $review}) {
            comment { id }
          }
        }
        """, variables: ["thread": .string(threadID), "body": .string(body), "review": pendingReviewID.map { .string($0) } ?? .null])
    }

    public func setThreadResolved(_ threadID: String, _ resolved: Bool) async throws {
        let mutation = resolved ? "resolveReviewThread" : "unresolveReviewThread"
        try await mutate("""
        mutation($thread: ID!) { \(mutation)(input: {threadId: $thread}) { thread { id isResolved } } }
        """, variables: ["thread": .string(threadID)])
    }

    public func setFileViewed(pullRequestID: String, path: String, _ viewed: Bool) async throws {
        let mutation = viewed ? "markFileAsViewed" : "unmarkFileAsViewed"
        try await mutate("""
        mutation($pullRequest: ID!, $path: String!) { \(mutation)(input: {pullRequestId: $pullRequest, path: $path}) { pullRequest { id } } }
        """, variables: ["pullRequest": .string(pullRequestID), "path": .string(path)])
    }
}
