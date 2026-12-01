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
}
