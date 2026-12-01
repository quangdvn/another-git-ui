import Foundation
import GitHubAPI
import Synchronization
import Testing
@testable import AppState

@MainActor
@Suite struct PullRequestStoreTests {
    nonisolated static let detail = #"""
    {"data":{"repository":{"pullRequest":{"id":"PR_1","number":1,"title":"t","url":"https://github.com/o/r/pull/1","state":"OPEN",
     "isDraft":false,"createdAt":"2026-12-01T00:00:00Z","updatedAt":"2026-12-01T00:00:00Z","author":{"login":"octo","avatarUrl":null},
     "baseRefName":"main","headRefName":"f","headRefOid":"abc","mergeable":"MERGEABLE","reviewDecision":null,"viewerDidAuthor":true,"additions":1,"deletions":0,
     "changedFiles":1,"bodyHTML":"","reviewRequests":{"nodes":[]},"latestReviews":{"nodes":[]},
     "files":{"totalCount":1,"nodes":[{"path":"README.md","additions":1,"deletions":0,"changeType":"MODIFIED","viewerViewedState":"UNVIEWED"}]},
     "reviewThreads":{"totalCount":0,"nodes":[]},"statusCheckRollup":null}}}}
    """#

    func store(mutationReply: String) -> PullRequestStore {
        let transport = FakeHTTPTransport { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            return HTTPURLResponse.reply(200, body.contains("PullRequestDetail") ? Self.detail : mutationReply, to: request)
        }
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        return PullRequestStore(summary: pullRequest("PR_1"), client: client)
    }

    @Test func viewedStaysWhenGitHubAccepts() async {
        let store = store(mutationReply: #"{"data":{"markFileAsViewed":{"pullRequest":{"id":"PR_1"}}}}"#)
        await store.load()
        #expect(store.isViewed("README.md") == false)
        await store.setViewed("README.md", true)
        #expect(store.isViewed("README.md") == true)
        #expect(store.actionError == nil)
    }

    @Test func viewedRevertsWhenGitHubRefuses() async {
        let store = store(mutationReply: #"{"data":{"markFileAsViewed":null},"errors":[{"type":"FORBIDDEN","message":"Must have push access"}]}"#)
        await store.load()
        await store.setViewed("README.md", true)
        #expect(store.isViewed("README.md") == false)
        #expect(store.actionError?.contains("Must have push access") == true)
    }

    @Test func aCommentStartsAReviewOnlyWhenNoneIsPending() async throws {
        let sent = Mutex<[String]>([])
        let transport = FakeHTTPTransport { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            if body.contains("PullRequestDetail") {
                return HTTPURLResponse.reply(200, Self.detail, to: request)
            }
            let name = ["addPullRequestReviewThread", "addPullRequestReview"].first { body.contains("\($0)(input") } ?? "other"
            sent.withLock { $0.append(name) }
            return HTTPURLResponse.reply(200, #"{"data":{"addPullRequestReview":{"pullRequestReview":{"id":"PRR_1"}}}}"#, to: request)
        }
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let store = PullRequestStore(summary: pullRequest("PR_1"), client: client)
        await store.load()

        #expect(await store.addComment(path: "README.md", line: 1, side: "RIGHT", body: "Typo"))
        #expect(sent.withLock { $0 } == ["addPullRequestReview", "addPullRequestReviewThread"])
    }
}
