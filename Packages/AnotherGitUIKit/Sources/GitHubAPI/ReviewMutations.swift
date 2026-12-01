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

    /// Starts the viewer's pending review and returns its ID. Comments added to it stay private until it's submitted.
    public func startReview(pullRequestID: String) async throws -> String {
        let response = try await mutate("""
        mutation($pullRequest: ID!) { addPullRequestReview(input: {pullRequestId: $pullRequest}) { pullRequestReview { id } } }
        """, variables: ["pullRequest": .string(pullRequestID)])
        guard let id = response.data["addPullRequestReview", "pullRequestReview", "id"]?.string else {
            throw GitHubError.decoding("addPullRequestReview returned no review ID")
        }
        return id
    }

    /// Adds a comment on `line` (or `startLine` through `line`) to a pending review. `side` is `LEFT` or `RIGHT`.
    public func addReviewComment(reviewID: String, path: String, line: Int, side: String, startLine: Int? = nil, body: String) async throws {
        try await mutate("""
        mutation($review: ID!, $path: String!, $line: Int!, $side: DiffSide!, $startLine: Int, $startSide: DiffSide, $body: String!) {
          addPullRequestReviewThread(input: {pullRequestReviewId: $review, path: $path, line: $line, side: $side,
                                             startLine: $startLine, startSide: $startSide, body: $body}) {
            thread { id }
          }
        }
        """, variables: [
            "review": .string(reviewID), "path": .string(path), "line": .int(line), "side": .string(side),
            "startLine": startLine.map { .int($0) } ?? .null, "startSide": startLine == nil ? .null : .string(side),
            "body": .string(body),
        ])
    }

    /// Submits the pending review, or posts a review in one step when there's none (e.g. a plain approval).
    public func submitReview(pullRequestID: String, pendingReviewID: String?, event: ReviewEvent, body: String?) async throws {
        let body: GraphQLValue = body.flatMap { $0.isEmpty ? nil : .string($0) } ?? .null
        if let pendingReviewID {
            try await mutate("""
            mutation($review: ID!, $event: PullRequestReviewEvent!, $body: String) {
              submitPullRequestReview(input: {pullRequestReviewId: $review, event: $event, body: $body}) { pullRequestReview { id state } }
            }
            """, variables: ["review": .string(pendingReviewID), "event": .string(event.rawValue), "body": body])
        } else {
            try await mutate("""
            mutation($pullRequest: ID!, $event: PullRequestReviewEvent!, $body: String) {
              addPullRequestReview(input: {pullRequestId: $pullRequest, event: $event, body: $body}) { pullRequestReview { id state } }
            }
            """, variables: ["pullRequest": .string(pullRequestID), "event": .string(event.rawValue), "body": body])
        }
    }

    /// Discards the pending review and every comment in it.
    public func deleteReview(reviewID: String) async throws {
        try await mutate("""
        mutation($review: ID!) { deletePullRequestReview(input: {pullRequestReviewId: $review}) { pullRequestReview { id } } }
        """, variables: ["review": .string(reviewID)])
    }
}

public enum ReviewEvent: String, Sendable, CaseIterable {
    case comment = "COMMENT"
    case approve = "APPROVE"
    case requestChanges = "REQUEST_CHANGES"
}

public enum Suggestion {
    /// A GitHub suggestion block: applying it replaces the commented lines with `lines`.
    public static func block(_ lines: [String]) -> String {
        "```suggestion\n" + lines.joined(separator: "\n") + "\n```"
    }
}
