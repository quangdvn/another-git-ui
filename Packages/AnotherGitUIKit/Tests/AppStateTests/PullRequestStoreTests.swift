import Foundation
import GitHubAPI
import Testing
@testable import AppState

@MainActor
@Suite struct PullRequestStoreTests {
    nonisolated static let detail = #"""
    {"data":{"repository":{"pullRequest":{"id":"PR_1","number":1,"title":"t","url":"https://github.com/o/r/pull/1","state":"OPEN",
     "isDraft":false,"createdAt":"2026-12-01T00:00:00Z","updatedAt":"2026-12-01T00:00:00Z","author":{"login":"octo","avatarUrl":null},
     "baseRefName":"main","headRefName":"f","headRefOid":"abc","mergeable":"MERGEABLE","reviewDecision":null,"additions":1,"deletions":0,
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
}
