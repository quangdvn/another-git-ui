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

    /// A running job, as `GET …/actions/jobs/{id}` returns it (fields checked live on 2026-12-03, values fake).
    @Test func readsARunningJobAndItsSteps() async throws {
        let body = #"""
        {"id":144046019689,"run_id":47045191370,"name":"build-and-test","status":"in_progress","conclusion":null,
         "started_at":"2026-12-03T05:48:10Z","completed_at":null,"html_url":"https://github.com/octo-org/app/actions/runs/47045191370/job/144046019689",
         "steps":[
          {"name":"Set up job","status":"completed","conclusion":"success","number":1,"started_at":"2026-12-03T05:48:10Z","completed_at":"2026-12-03T05:48:14Z"},
          {"name":"Test the package","status":"in_progress","conclusion":null,"number":5,"started_at":"2026-12-03T05:49:02Z","completed_at":null},
          {"name":"Build the app","status":"queued","conclusion":null,"number":6,"started_at":null,"completed_at":null}]}
        """#
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(200, body, to: $0) }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let job = try await github.job(repository: "octo-org/app", id: 144046019689)
        #expect(transport.requests.first?.url?.path == "/repos/octo-org/app/actions/jobs/144046019689")
        #expect(job.runID == 47045191370 && job.status == .inProgress && !job.isFinished && job.outcome == .pending)
        #expect(job.steps.map(\.status) == [.completed, .inProgress, .queued])
        #expect(job.steps.map(\.outcome) == [.success, .pending, .pending])
        #expect(job.steps[0].completedAt?.timeIntervalSince(job.steps[0].startedAt ?? .distantPast) == 4)
    }
}
