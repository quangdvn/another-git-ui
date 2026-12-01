import Foundation
import GHAuth
import Shell
import Testing
@testable import GitHubAPI

/// Opt-in writes on a throwaway PR that the owner opened in their own repo:
/// `AGUI_LIVE_WRITE=1 AGUI_SMOKE_PR=quangdvn/another-git-ui#8 swift test --filter GitHubAPIWriteTests`.
/// Never point it at someone else's repository.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE_WRITE"] == "1" && ProcessInfo.processInfo.environment["AGUI_SMOKE_PR"] != nil))
struct GitHubAPIWriteTests {
    func target() throws -> (repository: String, number: Int, owner: String) {
        let value = try #require(ProcessInfo.processInfo.environment["AGUI_SMOKE_PR"])
        let parts = value.split(separator: "#")
        let repository = String(try #require(parts.first))
        return (repository, try #require(Int(parts.last ?? "")), String(try #require(repository.split(separator: "/").first)))
    }

    func client(login: String) async throws -> GitHubClient {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let tokens = TokenProvider(cli: GhCLI(path: gh.path, runner: runner))
        let account = AccountID(host: "github.com", login: login)
        return GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in try await tokens.token(for: account) }
    }

    @Test func replyResolveAndViewedRoundTrip() async throws {
        let (repository, number, owner) = try target()
        let github = try await client(login: owner)
        var detail = try await github.pullRequest(repository: repository, number: number)
        let thread = try #require(detail.threads.first)
        let file = try #require(detail.files.first)
        let before = thread.comments.count

        try await github.replyToThread(thread.id, body: "Reply from Another Git UI's write smoke test.", pendingReviewID: nil)
        try await github.setThreadResolved(thread.id, true)
        detail = try await github.pullRequest(repository: repository, number: number)
        let resolved = try #require(detail.threads.first { $0.id == thread.id })
        print("live-write: replied comments \(before)→\(resolved.comments.count) resolved=\(resolved.isResolved)")
        #expect(resolved.comments.count == before + 1)
        #expect(resolved.isResolved)

        try await github.setThreadResolved(thread.id, false)
        try await github.setFileViewed(pullRequestID: detail.id, path: file.path, true)
        detail = try await github.pullRequest(repository: repository, number: number)
        print("live-write: unresolved=\(!(detail.threads.first { $0.id == thread.id }?.isResolved ?? true)) viewed=\(detail.files.first { $0.path == file.path }?.isViewed ?? false)")
        #expect(detail.threads.first { $0.id == thread.id }?.isResolved == false)
        #expect(detail.files.first { $0.path == file.path }?.isViewed == true)

        try await github.setFileViewed(pullRequestID: detail.id, path: file.path, false)
        detail = try await github.pullRequest(repository: repository, number: number)
        print("live-write: unviewed=\(!(detail.files.first { $0.path == file.path }?.isViewed ?? true))")
        #expect(detail.files.first { $0.path == file.path }?.isViewed == false)
    }

    @Test func pendingReviewSubmitDiscardAndSelfApproval() async throws {
        let (repository, number, owner) = try target()
        let github = try await client(login: owner)
        var detail = try await github.pullRequest(repository: repository, number: number)
        if let leftover = detail.pendingReviewID {
            try await github.deleteReview(reviewID: leftover)
        }
        let file = try #require(detail.files.first)
        let threadsBefore = detail.threadCount

        let review = try await github.startReview(pullRequestID: detail.id)
        try await github.addReviewComment(
            reviewID: review, path: file.path, line: 1, side: "RIGHT",
            body: "Suggestion from the smoke test:\n\(Suggestion.block(["# Throwaway (edited by a suggestion)"]))"
        )
        detail = try await github.pullRequest(repository: repository, number: number)
        print("live-write: pending=\(detail.pendingReviewID == review) pendingComments=\(detail.pendingCommentCount)")
        #expect(detail.pendingReviewID == review)
        #expect(detail.pendingCommentCount == 1)

        try await github.submitReview(pullRequestID: detail.id, pendingReviewID: review, event: .comment, body: "Smoke test review from Another Git UI.")
        detail = try await github.pullRequest(repository: repository, number: number)
        print("live-write: submitted threads \(threadsBefore)→\(detail.threadCount) latest=\(detail.latestReviews.map { "\($0.author ?? "?"):\($0.state)" }) pending=\(detail.pendingReviewID ?? "none")")
        // `latestReviews` leaves out the author's own reviews, so the thread count is the evidence here.
        #expect(detail.pendingReviewID == nil)
        #expect(detail.threadCount == threadsBefore + 1)

        let discarded = try await github.startReview(pullRequestID: detail.id)
        try await github.addReviewComment(reviewID: discarded, path: file.path, line: 2, side: "RIGHT", body: "This one gets discarded.")
        try await github.deleteReview(reviewID: discarded)
        // The thread count can include the discarded thread for a few seconds after the delete.
        for _ in 0..<5 {
            detail = try await github.pullRequest(repository: repository, number: number)
            if detail.threadCount == threadsBefore + 1 { break }
            try await Task.sleep(for: .seconds(1.5))
        }
        print("live-write: discarded pending=\(detail.pendingReviewID ?? "none") threads=\(detail.threadCount)")
        #expect(detail.pendingReviewID == nil)
        #expect(detail.threadCount == threadsBefore + 1)

        do {
            try await github.submitReview(pullRequestID: detail.id, pendingReviewID: nil, event: .approve, body: "")
            Issue.record("GitHub accepted a self-approval")
        } catch {
            print("live-write: self-approval refused: \(error.localizedDescription)")
        }
    }

    /// Run against a throwaway PR whose base is also a throwaway branch, so `main` never changes.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AGUI_SMOKE_MERGE"] == "1"))
    func mergeIntoAThrowawayBase() async throws {
        let (repository, number, owner) = try target()
        let github = try await client(login: owner)
        var detail = try await github.pullRequest(repository: repository, number: number)
        try #require(detail.baseRef.hasPrefix("smoke/"), "Refusing to merge into \(detail.baseRef)")
        let method = detail.allowedMergeMethods.contains(.squash) ? PullRequestDetail.MergeMethod.squash : try #require(detail.allowedMergeMethods.first)
        print("live-write: merging \(detail.headRef)→\(detail.baseRef) state=\(detail.mergeStateStatus) methods=\(detail.allowedMergeMethods.map(\.rawValue)) with \(method.rawValue)")
        try await github.merge(pullRequestID: detail.id, method: method, headOid: detail.headOid)
        detail = try await github.pullRequest(repository: repository, number: number)
        print("live-write: state=\(detail.state)")
        #expect(detail.state == .merged)
    }
}
