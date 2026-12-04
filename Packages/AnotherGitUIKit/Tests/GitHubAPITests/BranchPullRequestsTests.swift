import Foundation
import Testing
@testable import GitHubAPI

@Suite struct BranchPullRequestsTests {
    /// CR-13: each branch's open pull request, else its latest one; a fork's pull request that reuses the name is
    /// skipped; a branch with none is on GitHub or isn't. Branch names travel as variables, never in the document.
    @Test func eachBranchGetsItsOwnPullRequestAndNamesStayOutOfTheQuery() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{"repository":{
              "defaultBranchRef":{"name":"main"},
              "r0":{"name":"feat/graph"},
              "p0":{"nodes":[
                {"number":9,"title":"From a fork","url":"https://github.com/octo/app/pull/9","state":"OPEN","isDraft":false,"isCrossRepository":true},
                {"number":7,"title":"Old try","url":"https://github.com/octo/app/pull/7","state":"CLOSED","isDraft":false,"isCrossRepository":false},
                {"number":8,"title":"Graph","url":"https://github.com/octo/app/pull/8","state":"OPEN","isDraft":true,"isCrossRepository":false,"baseRefName":"feat/layout"}]},
              "r1":null,
              "p1":{"nodes":[{"number":5,"title":"Done","url":"https://github.com/octo/app/pull/5","state":"MERGED","isDraft":false,"isCrossRepository":false,"headRefOid":"5555555555555555555555555555555555555555"}]},
              "r2":{"name":"pushed"},
              "p2":{"nodes":[]},
              "r3":null,
              "p3":{"nodes":[{"number":4,"title":"Theirs","url":"https://github.com/octo/app/pull/4","state":"OPEN","isDraft":false,"isCrossRepository":true}]}
            },"rateLimit":{"cost":1,"remaining":4999}}}
            """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let found = try await github.branchPullRequests(["feat/graph", "merged\"){ evil }", "pushed", "local-only", "pushed"], owner: "octo", name: "app")

        #expect(found.defaultBranch == "main")
        #expect(found.cost == 1)
        #expect(found.branches == [
            "feat/graph": .init(isOnGitHub: true, pullRequest: BranchPullRequest(number: 8, title: "Graph", url: URL(string: "https://github.com/octo/app/pull/8")!, state: .draft, base: "feat/layout")),
            "merged\"){ evil }": .init(isOnGitHub: false, pullRequest: BranchPullRequest(number: 5, title: "Done", url: URL(string: "https://github.com/octo/app/pull/5")!, state: .merged,
                                                                                      head: String(repeating: "5", count: 40))),
            "pushed": .init(isOnGitHub: true),
            "local-only": .init(isOnGitHub: false),
        ])
        #expect(transport.requests.count == 1)
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let query = body?["query"] as? String ?? ""
        let variables = body?["variables"] as? [String: Any] ?? [:]
        #expect(!query.contains("evil") && !query.contains("feat/graph"))
        #expect(query.contains("p3: pullRequests(headRefName: $h3") && !query.contains("$h4") && query.contains("headRefOid"))
        #expect(variables["h1"] as? String == "merged\"){ evil }")
        #expect(variables["q0"] as? String == "refs/heads/feat/graph")
    }

    /// More than 50 branches take several queries; none still asks once, for the default branch.
    @Test func branchesAreLookedUpFiftyAtATime() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"{"data":{"repository":{"defaultBranchRef":{"name":"trunk"}}}}"#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let many = try await github.branchPullRequests((0..<120).map { "topic-\($0)" }, owner: "octo", name: "app")
        #expect(transport.requests.count == 3)
        #expect(many.branches.count == 120 && many.branches.values.allSatisfy { !$0.isOnGitHub && $0.pullRequest == nil })

        let none = try await github.branchPullRequests([], owner: "octo", name: "app")
        #expect(transport.requests.count == 4)
        #expect(none.defaultBranch == "trunk" && none.branches.isEmpty)
    }
}
