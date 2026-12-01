import Foundation
import Testing
@testable import GitHubAPI

@Suite struct RemoteHistoryTests {
    static let commit = #"{"oid":"OID","messageHeadline":"feat: graph","authoredDate":"2026-12-01T10:00:00Z","url":"https://github.com/octo/app/commit/OID","author":{"name":"Ada"},"associatedPullRequests":{"nodes":[{"number":15,"title":"feat: graph","url":"https://github.com/octo/app/pull/15","state":"MERGED"}]}}"#

    @Test func aFileHistoryAsksForThePathFromTheHead() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"{"data":{"repository":{"object":{"history":{"nodes":[\#(Self.commit)]}}}}}"#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let commits = try await github.fileHistory(owner: "octo", name: "app", revision: "abc123", path: "Sources/App.swift")

        #expect(commits.map(\.headline) == ["feat: graph"])
        #expect(commits.first?.pullRequest?.number == 15)
        #expect(commits.first?.authoredDate == Date(timeIntervalSince1970: 1_796_119_200))
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let variables = body?["variables"] as? [String: Any]
        #expect((body?["query"] as? String)?.contains("history(path: $path, first: $first)") == true)
        #expect(variables?["revision"] as? String == "abc123")
        #expect(variables?["path"] as? String == "Sources/App.swift")
    }

    @Test func aBlameComesWithGitHubsAgesAndTheFileText() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{"repository":{
              "object":{"blame":{"ranges":[{"startingLine":1,"endingLine":2,"age":10,"commit":\#(Self.commit)},{"startingLine":3,"endingLine":3,"age":1,"commit":\#(Self.commit)}]}},
              "file":{"text":"a\nb\nc\n","isBinary":false,"isTruncated":false}
            }}}
            """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let blame = try await github.blame(owner: "octo", name: "app", revision: "abc123", path: "README.md")

        #expect(blame.text == "a\nb\nc\n")
        #expect(blame.ranges.map(\.lines) == [1...2, 3...3])
        #expect(blame.ranges.map(\.age) == [10, 1])
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        #expect((body?["variables"] as? [String: Any])?["file"] as? String == "abc123:README.md")
    }

    @Test func aBinaryFileHasNoText() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"{"data":{"repository":{"object":{"blame":{"ranges":[]}},"file":{"text":null,"isBinary":true,"isTruncated":false}}}}"#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let blame = try await github.blame(owner: "octo", name: "app", revision: "abc123", path: "logo.png")

        #expect(blame.text == nil)
    }
}
