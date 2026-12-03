import Foundation
import GHAuth
import GitHubAPI
import Shell
import Synchronization
import Testing
@testable import AppState

@MainActor
@Suite struct MergeStoreTests {
    nonisolated static let pending = #"{"status":"pending","details":{"message":"accepted","uuid":"6d8f-41aa","merge_method":"squash","merge_action":"direct_merge","expected_head_sha":"abc"}}"#

    /// Answers the detail query, `merge-async` with `put`, each poll with the next of `polls`, and GraphQL mutations.
    nonisolated static func transport(
        detail: String = PullRequestStoreTests.detail,
        put: (status: Int, body: String),
        polls: [String] = []
    ) -> FakeHTTPTransport {
        let remaining = Mutex(polls)
        return FakeHTTPTransport { request in
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            switch (request.httpMethod, request.url?.path ?? "") {
            case ("PUT", let path) where path.hasSuffix("/merge-async"):
                return HTTPURLResponse.reply(put.status, put.body, to: request)
            case ("GET", let path) where path.contains("/merge-async/"):
                let next = remaining.withLock { $0.isEmpty ? Self.pending : $0.removeFirst() }
                return HTTPURLResponse.reply(200, next, to: request)
            default:
                return HTTPURLResponse.reply(200, body.contains("PullRequestDetail") ? detail : #"{"data":{"mergePullRequest":{"pullRequest":{"id":"PR_1","state":"MERGED"}}}}"#, to: request)
            }
        }
    }

    /// Records the store's waits instead of sleeping.
    final class Waits: Sendable {
        private let durations = Mutex<[Duration]>([])
        var all: [Duration] { durations.withLock { $0 } }
        func record(_ duration: Duration) { durations.withLock { $0.append(duration) } }
    }

    func store(_ transport: FakeHTTPTransport, waits: Waits = Waits()) -> PullRequestStore {
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        return PullRequestStore(summary: pullRequest("PR_1"), client: client, sleep: { waits.record($0) })
    }

    @Test func waitsForGitHubToFinishTheMerge() async throws {
        let transport = Self.transport(put: (202, Self.pending), polls: [Self.pending, #"{"status":"merged","details":{"message":"merged","sha":"f00d"}}"#])
        let waits = Waits()
        let store = store(transport, waits: waits)
        await store.load()
        #expect(await store.merge(.squash))
        #expect(store.actionError == nil)
        #expect(!store.isMerging)
        #expect(waits.all == [.seconds(1), .seconds(1)])
        let paths = transport.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }
        #expect(paths.filter { $0.contains("merge-async") } == [
            "PUT /repos/octo-org/app/pulls/1/merge-async",
            "GET /repos/octo-org/app/pulls/1/merge-async/6d8f-41aa",
            "GET /repos/octo-org/app/pulls/1/merge-async/6d8f-41aa",
        ])
    }

    @Test func showsMergingWhileGitHubWorks() async throws {
        let transport = Self.transport(put: (202, Self.pending), polls: [#"{"status":"merged","details":{"message":"merged","sha":"f00d"}}"#])
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let seen = Mutex<[Bool]>([])
        var store: PullRequestStore!
        store = PullRequestStore(summary: pullRequest("PR_1"), client: client, sleep: { _ in
            let merging = await MainActor.run { store.isMerging }
            seen.withLock { $0.append(merging) }
        })
        await store.load()
        #expect(await store.merge(.squash))
        #expect(seen.withLock { $0 } == [true])
        #expect(!store.isMerging)
    }

    @Test func aFailedMergeShowsGitHubsReason() async throws {
        let transport = Self.transport(put: (202, Self.pending), polls: [#"{"status":"failed","details":{"message":"Head branch was modified"}}"#])
        let store = store(transport)
        await store.load()
        #expect(await store.merge(.squash) == false)
        #expect(store.actionError == "GitHub couldn't merge: Head branch was modified")
    }

    @Test func aServerWithoutAsyncMergeMergesWithGraphQL() async throws {
        let transport = Self.transport(put: (404, #"{"message":"Not Found"}"#))
        let store = store(transport)
        await store.load()
        #expect(await store.merge(.merge))
        let mutation = transport.requests.compactMap { $0.httpBody.map { String(decoding: $0, as: UTF8.self) } }.first { $0.contains("mergePullRequest") }
        #expect(mutation?.contains(#""head":"abc""#) == true)
    }

    @Test(arguments: [(#""mergeStateStatus":"BLOCKED","viewerCanMergeAsAdmin":true,"#, true), (#""mergeStateStatus":"CLEAN","viewerCanMergeAsAdmin":true,"#, false)])
    func onlyAnAdminMergingABlockedPullRequestBypassesRules(fields: String, bypass: Bool) async throws {
        let detail = PullRequestStoreTests.detail.replacingOccurrences(of: #""mergeable":"MERGEABLE","#, with: #""mergeable":"MERGEABLE","# + fields)
        let transport = Self.transport(detail: detail, put: (200, #"{"status":"merged","details":{"message":"merged","sha":"f00d"}}"#))
        let store = store(transport)
        await store.load()
        #expect(await store.merge(.squash))
        let put = try #require(transport.requests.first { $0.httpMethod == "PUT" })
        let body = try #require(try JSONSerialization.jsonObject(with: put.httpBody ?? Data()) as? [String: Any])
        #expect(body["bypass_rules"] as? Bool == bypass)
    }

    @Test func stopsCheckingAfterAboutTwoMinutes() async throws {
        let transport = Self.transport(put: (202, Self.pending))
        let waits = Waits()
        let store = store(transport, waits: waits)
        await store.load()
        #expect(await store.merge(.squash) == false)
        #expect(store.actionError == GitHubError.stillMerging.localizedDescription)
        #expect(waits.all.count == PullRequestStore.mergeChecks)
        #expect(waits.all.reduce(.zero, +) == .seconds(10 + 40 * 3))
    }
}

/// Opt-in, and it writes: `AGUI_LIVE=1 AGUI_LIVE_MERGE_PR=<n> swift test --package-path Packages/AnotherGitUIKit --filter MergeLiveTests`.
/// Merges throwaway pull request <n> of quangdvn/another-git-ui through `merge-async`, as quangdvn, with the real
/// polling. It refuses a pull request whose base is `main`, so a test never lands there.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE"] == "1" && ProcessInfo.processInfo.environment["AGUI_LIVE_MERGE_PR"] != nil))
struct MergeLiveTests {
    @Test func aThrowawayPullRequestMergesThroughMergeAsync() async throws {
        let number = try #require(Int(ProcessInfo.processInfo.environment["AGUI_LIVE_MERGE_PR"] ?? ""))
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let tokens = TokenProvider(cli: GhCLI(path: gh.path, runner: runner))
        let account = AccountID(host: "github.com", login: "quangdvn")
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in try await tokens.token(for: account) }
        let store = PullRequestStore(summary: try await client.pullRequestSummary(repository: "quangdvn/another-git-ui", number: number), client: client)
        await store.load()
        let detail = try #require(store.detail)
        try #require(detail.baseRef != "main", "a live merge test never merges into main")
        let started = ContinuousClock.now

        let merged = await store.merge(.squash)

        print("live: merge-async #\(number) \(detail.headRef) → \(detail.baseRef) merged=\(merged) state=\(String(describing: store.detail?.state)) error=\(store.actionError ?? "none") in \(ContinuousClock.now - started)")
        #expect(merged)
        #expect(store.detail?.state == .merged)
    }
}
