import Foundation
import GitHubAPI
import Synchronization
import Testing

@Suite struct ReferencesTests {
    /// M7 step 5: one query for the numbers, each an aliased `issueOrPullRequest`. A number nothing has comes back null
    /// beside a `NOT_FOUND` error and is left out; one past GraphQL's `Int` isn't asked.
    @Test func issuesAndPullRequestsComeInOneQuery() async throws {
        let reply = #"""
        {"data":{"repository":{
          "r7":{"__typename":"Issue","number":7,"title":"Graph lanes overflow","url":"https://github.com/octo/app/issues/7","state":"OPEN"},
          "r12":{"__typename":"PullRequest","number":12,"title":"feat: graph","url":"https://github.com/octo/app/pull/12","state":"MERGED","isDraft":false},
          "r13":{"__typename":"PullRequest","number":13,"title":"wip: lanes","url":"https://github.com/octo/app/pull/13","state":"OPEN","isDraft":true},
          "r99":null}},
         "errors":[{"type":"NOT_FOUND","path":["repository","r99"],"message":"Could not resolve to an issue or pull request with the number of 99."}]}
        """#
        let transport = FakeHTTPTransport { request in HTTPURLResponse.reply(200, reply, to: request) }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let found = try await github.references([12, 7, 13, 99, 12, 9_999_999_999], owner: "octo", name: "app")

        #expect(found == [
            7: ReferenceSummary(kind: .issue, number: 7, title: "Graph lanes overflow", url: URL(string: "https://github.com/octo/app/issues/7")!, state: .open),
            12: ReferenceSummary(kind: .pullRequest, number: 12, title: "feat: graph", url: URL(string: "https://github.com/octo/app/pull/12")!, state: .merged),
            13: ReferenceSummary(kind: .pullRequest, number: 13, title: "wip: lanes", url: URL(string: "https://github.com/octo/app/pull/13")!, state: .draft),
        ])
        #expect(transport.requests.count == 1)
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let query = body?["query"] as? String ?? ""
        #expect(["r7:", "r12:", "r13:", "r99:"].allSatisfy(query.contains))
        #expect(!query.contains("9999999999"))
        #expect((body?["variables"] as? [String: Any])?["name"] as? String == "app")
    }

    /// A repository's own autolinks, read by an admin; anyone else gets 404, which means none.
    @Test func aRepositorysAutolinksAreReadWhereAllowed() async throws {
        let replies = Mutex([
            (200, #"[{"id":1,"key_prefix":"ABC-","url_template":"https://tracker.example.com/ABC-<num>","is_alphanumeric":false},{"id":2,"key_prefix":"T-","url_template":"https://t.example/<num>"}]"#),
            (404, #"{"message":"Not Found"}"#),
        ])
        let transport = FakeHTTPTransport { request in
            let (status, body) = replies.withLock { $0.removeFirst() }
            return HTTPURLResponse.reply(status, body, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        #expect(try await github.repositoryAutolinks(owner: "octo", name: "app") == [
            RepositoryAutolink(keyPrefix: "ABC-", urlTemplate: "https://tracker.example.com/ABC-<num>", isAlphanumeric: false),
            RepositoryAutolink(keyPrefix: "T-", urlTemplate: "https://t.example/<num>", isAlphanumeric: nil),
        ])
        #expect(try await github.repositoryAutolinks(owner: "octo", name: "app") == [])
        #expect(transport.requests.first?.url?.path() == "/repos/octo/app/autolinks")
    }
}
