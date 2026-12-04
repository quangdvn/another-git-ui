import Foundation
import Synchronization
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

    /// M8: many commits' authors at once, 50 a query, the IDs only in the variables; one that isn't an ID never goes.
    @Test func commitAuthorsAreLookedUpTogether() async throws {
        let ids = ["a", "b", "c"].map { String(repeating: $0, count: 64) }
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
                {"data":{"repository":{
                  "c0":{"author":{"user":{"avatarUrl":"https://avatars.githubusercontent.com/u/1?s=64"}}},
                  "c1":{"author":{"user":null}},
                  "c2":null}}}
                """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let authors = try await github.commitAuthors(ids + [#"HEAD") { evil }"#, ids[0]], owner: "octo", name: "app")

        #expect(authors == [
            ids[0]: .user(avatarURL: URL(string: "https://avatars.githubusercontent.com/u/1?s=64")!),
            ids[1]: .noUser,
            ids[2]: .unknownCommit,
            #"HEAD") { evil }"#: .unknownCommit,
        ])
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let query = body?["query"] as? String ?? ""
        #expect(!query.contains(ids[0]) && !query.contains("evil") && query.contains("c2: object(oid: $o2)") && !query.contains("$o3"))
        #expect((body?["variables"] as? [String: Any])?["o1"] as? String == ids[1])

        _ = try await github.commitAuthors((0..<120).map { String(format: "%040x", $0) }, owner: "octo", name: "app")
        #expect(transport.requests.count == 4)
    }

    /// CR-17: a commit author's GitHub user, with the commit's ID only in the variables.
    @Test func aCommitsAuthorIsLookedUpWithItsIDAsAVariable() async throws {
        let id = String(repeating: "c", count: 40)
        let replies = Mutex([
            #"{"data":{"repository":{"object":{"author":{"user":{"avatarUrl":"https://avatars.githubusercontent.com/u/1?s=64"}}}}}}"#,
            #"{"data":{"repository":{"object":{"author":{"user":null}}}}}"#,
            #"{"data":{"repository":{"object":null}}}"#,
        ])
        let transport = FakeHTTPTransport { request in HTTPURLResponse.reply(200, replies.withLock { $0.removeFirst() }, to: request) }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        #expect(try await github.commitAuthor(id, owner: "octo", name: "app") == .user(avatarURL: URL(string: "https://avatars.githubusercontent.com/u/1?s=64")!))
        #expect(try await github.commitAuthor(id, owner: "octo", name: "app") == .noUser)
        #expect(try await github.commitAuthor(id, owner: "octo", name: "app") == .unknownCommit)
        #expect(try await github.commitAuthor(#"HEAD") { evil }"#, owner: "octo", name: "app") == .unknownCommit)

        #expect(transport.requests.count == 3)
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let query = body?["query"] as? String ?? ""
        #expect(!query.contains(id))
        #expect((body?["variables"] as? [String: Any])?["oid"] as? String == id)
    }
}
