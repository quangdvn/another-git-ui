import Foundation
import Synchronization
import Testing
@testable import GitHubAPI

/// M9 step 4: what orders a pull request's files for review.
@Suite struct ReviewOrderAPITests {
    @Test func readsTheOpenPullRequestsPathsAndTheQuerysCost() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{"repository":{"pullRequests":{"nodes":[
              {"number":7,"files":{"nodes":[{"path":"a.swift"},{"path":"b.swift"}]}},
              {"number":9,"files":null},
              null
            ]}},"rateLimit":{"cost":1}}}
            """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let open = try await github.openPullRequestPaths(repository: "octo/app")

        #expect(open == OpenPullRequestPaths(byNumber: [7: ["a.swift", "b.swift"], 9: []], cost: 1))
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let variables = body?["variables"] as? [String: Any] ?? [:]
        #expect(variables["count"] as? Int == 50)
        let query = body?["query"] as? String ?? ""
        #expect(query.contains("orderBy: {field: UPDATED_AT, direction: DESC}"))
    }

    @Test func readsTheGitAttributesAtTheHead() async throws {
        let reply = Mutex(#"{"data":{"repository":{"file":{"text":"*.pb.go linguist-generated\n","isBinary":false}}}}"#)
        let transport = FakeHTTPTransport { request in HTTPURLResponse.reply(200, reply.withLock { $0 }, to: request) }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        #expect(try await github.gitAttributes(repository: "octo/app", commit: "abc") == "*.pb.go linguist-generated\n")
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        #expect((body?["variables"] as? [String: Any])?["expression"] as? String == "abc:.gitattributes")

        reply.withLock { $0 = #"{"data":{"repository":{"file":{"text":"* linguist-generated\n","isBinary":false,"isTruncated":true}}}}"# }
        #expect(try await github.gitAttributes(repository: "octo/app", commit: "abc") == nil, "cut at 512,000 bytes, it would lose its last rules")

        reply.withLock { $0 = #"{"data":{"repository":{"file":null}}}"# }
        #expect(try await github.gitAttributes(repository: "octo/app", commit: "abc") == nil, "the repository has none")

        reply.withLock { $0 = #"{"data":{"repository":null},"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a Repository with the name 'octo/app'."}]}"# }
        await #expect(throws: GitHubError.self) {
            try await github.gitAttributes(repository: "octo/app", commit: "abc")
        }
    }
}
