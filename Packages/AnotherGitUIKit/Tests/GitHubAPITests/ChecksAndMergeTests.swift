import Foundation
import Testing
@testable import GitHubAPI

@Suite struct ChecksAndMergeTests {
    @Test func jobLogsFollowTheSignedRedirectWithoutOurToken() async throws {
        let transport = FakeHTTPTransport { request in
            if request.url?.host() == "api.github.com" {
                return HTTPURLResponse.reply(302, headers: ["Location": "https://results.example.com/log.txt?sig=abc"], to: request)
            }
            return HTTPURLResponse.reply(200, "2026-12-01T10:00:00Z build ok\n", to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let log = try await github.jobLog(repository: "octo-org/app", jobID: 11)

        #expect(log == "2026-12-01T10:00:00Z build ok\n")
        #expect(transport.requests.map { $0.url?.host() } == ["api.github.com", "results.example.com"])
        #expect(transport.requests[0].url?.path() == "/repos/octo-org/app/actions/jobs/11/logs")
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer gho_TEST")
        #expect(transport.requests[1].value(forHTTPHeaderField: "Authorization") == nil)
        #expect(transport.followedRedirects == [false, true])
    }

    @Test func mergeGuardsTheHeadAndAutoMergeTogglesBothWays() async throws {
        let transport = FakeHTTPTransport { request in HTTPURLResponse.reply(200, #"{"data":{"ok":{"id":"1"}}}"#, to: request) }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        func last() throws -> (String, [String: Any]) {
            let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.last?.httpBody)) as? [String: Any]
            return (body?["query"] as? String ?? "", body?["variables"] as? [String: Any] ?? [:])
        }

        try await github.merge(pullRequestID: "PR_1", method: .squash, headOid: "abc123")
        var (query, variables) = try last()
        #expect(query.contains("mergePullRequest"))
        #expect(variables["method"] as? String == "SQUASH")
        #expect(variables["head"] as? String == "abc123")

        try await github.setAutoMerge(pullRequestID: "PR_1", enabled: true, method: .rebase)
        (query, variables) = try last()
        #expect(query.contains("enablePullRequestAutoMerge"))
        #expect(variables["method"] as? String == "REBASE")

        try await github.setAutoMerge(pullRequestID: "PR_1", enabled: false, method: .rebase)
        #expect(try last().0.contains("disablePullRequestAutoMerge"))
    }
}
