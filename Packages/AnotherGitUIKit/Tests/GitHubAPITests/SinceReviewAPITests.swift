import Foundation
import Testing
@testable import GitHubAPI

/// M9 step 3: the pull request's commits, paged as GitHub lists them.
@Suite struct SinceReviewAPITests {
    @Test func aPullRequestsCommitsArePagedUpToGitHubsLimit() async throws {
        func page(_ range: Range<Int>) -> String {
            "[" + range.map { #"{"sha":"c\#($0)","parents":[{"sha":"p"}\#($0 == 101 ? #",{"sha":"base"}"# : "")]}"# }.joined(separator: ",") + "]"
        }
        let (first, second) = (page(0..<100), page(100..<103))
        let transport = FakeHTTPTransport { request in
            let query = request.url?.query ?? ""
            #expect(query.contains("per_page=100"))
            return HTTPURLResponse.reply(200, query.contains("page=2") ? second : first, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let commits = try await github.pullRequestCommits(repository: "o/r", number: 7)

        #expect(commits.count == 103)
        #expect(commits[101] == PullRequestCommit(sha: "c101", parents: ["p", "base"]))
        #expect(transport.requests.count == 2, "a short page is the last")
        #expect(transport.requests.first?.url?.path == "/repos/o/r/pulls/7/commits")
    }
}
