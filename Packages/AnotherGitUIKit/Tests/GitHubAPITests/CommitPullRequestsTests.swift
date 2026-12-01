import Foundation
import Testing
@testable import GitHubAPI

@Suite struct CommitPullRequestsTests {
    @Test func commitsAreLookedUpByAliasAndOnlyObjectIDsGetIn() async throws {
        let sha1 = String(repeating: "a", count: 40)
        let sha256 = String(repeating: "b", count: 64)
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{"repository":{
              "c0":{"associatedPullRequests":{"nodes":[{"number":12,"title":"feat: graph","url":"https://github.com/octo/app/pull/12","state":"MERGED"}]}},
              "c1":{"associatedPullRequests":{"nodes":[]}}
            }}}
            """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let found = try await github.pullRequests(forCommits: [sha1, #"HEAD") { evil }"#, sha256, "ABCDEF0123456789ABCDEF0123456789ABCDEF01"], owner: "octo", name: "app")

        #expect(found == [sha1: CommitPullRequest(number: 12, title: "feat: graph", url: URL(string: "https://github.com/octo/app/pull/12")!, state: "MERGED")])
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let query = body?["query"] as? String ?? ""
        #expect(query.contains(#"c0: object(oid: "\#(sha1)")"#))
        #expect(query.contains(#"c1: object(oid: "\#(sha256)")"#))
        #expect(!query.contains("evil"))
        #expect(!query.contains("ABCDEF"))
        #expect((body?["variables"] as? [String: Any])?["owner"] as? String == "octo")
    }

    @Test func moreThanAHundredCommitsTakeSeveralQueries() async throws {
        let transport = FakeHTTPTransport { request in HTTPURLResponse.reply(200, #"{"data":{"repository":{}}}"#, to: request) }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let found = try await github.pullRequests(forCommits: (0..<250).map { String(format: "%040x", $0) }, owner: "octo", name: "app")

        #expect(found.isEmpty)
        #expect(transport.requests.count == 3)
    }
}
