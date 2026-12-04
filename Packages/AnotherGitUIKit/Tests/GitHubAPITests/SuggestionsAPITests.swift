import Foundation
import Testing
@testable import GitHubAPI

/// M9 step 5, part two: reading files at a pull request's head, and committing to its branch.
@Suite struct SuggestionsAPITests {
    @Test func filesAreReadInOneQueryWithTheirPathsInVariables() async throws {
        // Blob IDs from `git hash-object`: SHA-1 for most, SHA-256 for f7. f6 is GitHub's UTF-8 text for the Latin-1
        // bytes c1 e9 0a, whose ID doesn't match it.
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{"repository":{"object":{
              "f0":{"mode":33188,"object":{"oid":"67bbe3ba8e768c60a01fd1ece2faa2a3b5791f69","text":"let a = 1\n","isBinary":false,"isTruncated":false}},
              "f1":{"mode":33188,"object":{"oid":"1111111111111111111111111111111111111111","text":null,"isBinary":true,"isTruncated":false}},
              "f2":{"mode":33188,"object":{"oid":"2222222222222222222222222222222222222222","text":"cut","isBinary":false,"isTruncated":true}},
              "f3":null,
              "f4":{"mode":33261,"object":{"oid":"f5bdd214e01603ecd6c83be9f66d88579c588ec6","text":"run\n","isBinary":false,"isTruncated":false}},
              "f5":{"mode":40960,"object":{"oid":"f5bdd214e01603ecd6c83be9f66d88579c588ec6","text":"run\n","isBinary":false,"isTruncated":false}},
              "f6":{"mode":33188,"object":{"oid":"b92efe4cd27ac79e0dd7641144483dfe96ce2879","text":"Áé\n","isBinary":false,"isTruncated":false}},
              "f7":{"mode":33188,"object":{"oid":"3db2161ad0e00fd6f3a211eb3cbc41c5b4a869d5a8f30b19c34213a05e1625e8","text":"let a = 1\n","isBinary":false,"isTruncated":false}}
            }}},
            "errors":[{"type":"NOT_FOUND","path":["repository","object","f3"],"message":"Could not resolve file for path 'gone'."}]}
            """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let texts = try await github.fileTexts(
            repository: "octo/app", commit: "abc",
            paths: ["a.swift", "logo.png", "big.json", "gone\"){ evil }", "run.sh", "link", "latin1.txt", "b.swift"]
        )

        #expect(texts == ["a.swift": "let a = 1\n", "b.swift": "let a = 1\n"], "binary, cut, missing, executable, linked and converted files are left out")
        let data = try #require(transport.requests.first?.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let query = body["query"] as? String ?? ""
        #expect(!query.contains("evil") && !query.contains("a.swift"))
        #expect(query.contains("f3: file(path: $p3)"))
        let variables = body["variables"] as? [String: Any]
        #expect(variables?["p3"] as? String == "gone\"){ evil }")
        #expect(variables?["commit"] as? String == "abc")
    }

    @Test func aCommitGoesOnTheBranchOnlyIfItHasntMoved() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"{"data":{"createCommitOnBranch":{"commit":{"oid":"c0ffee"}}}}"#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let oid = try await github.createCommit(
            onBranch: "feat/x", repository: "fork/app", expectedHeadOid: "abc", headline: "Apply suggestions",
            files: ["b.swift": "B", "a.swift": "é\n"]
        )

        #expect(oid == "c0ffee")
        let data = try #require(transport.requests.first?.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let input = try #require((body["variables"] as? [String: Any])?["input"] as? [String: Any])
        #expect(input["expectedHeadOid"] as? String == "abc")
        #expect(input["branch"] as? [String: String] == ["repositoryNameWithOwner": "fork/app", "branchName": "feat/x"])
        let additions = (input["fileChanges"] as? [String: Any])?["additions"] as? [[String: String]]
        #expect(additions == [
            ["path": "a.swift", "contents": Data("é\n".utf8).base64EncodedString()],
            ["path": "b.swift", "contents": Data("B".utf8).base64EncodedString()],
        ])
    }

    @Test func theDetailSaysWhoCanApplySuggestionsAndWhereTheBranchIs() async throws {
        let response = PullRequestDetailTests.response
            .replacingOccurrences(of: #""headRefName":"feat/graph""#, with: #""headRefName":"feat/graph","headRepository":{"nameWithOwner":"octo-fork/app"},"viewerCanApplySuggestion":true"#)
            .replacingOccurrences(of: #""diffSide":"LEFT""#, with: #""diffSide":"LEFT","startDiffSide":"LEFT""#)
            .replacingOccurrences(of: #""createdAt":"2026-11-29T12:00:00Z"}"#, with: #""createdAt":"2026-11-29T12:00:00Z","isMinimized":true}"#)
        let transport = FakeHTTPTransport { request in HTTPURLResponse.reply(200, response, to: request) }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let detail = try await github.pullRequest(repository: "octo-org/app", number: 42)

        #expect(detail.viewerCanApplySuggestion)
        #expect(detail.headRepository == "octo-fork/app")
        #expect(detail.threads.first?.startSide == "LEFT")
        #expect(detail.threads.first?.comments.first?.isMinimized == true, "hidden on GitHub")
        #expect(String(decoding: try #require(transport.requests.first?.httpBody), as: UTF8.self).contains("isMinimized"))
        let original = try await GitHubClient(host: GitHubHost("github.com")!, transport: FakeHTTPTransport { HTTPURLResponse.reply(200, PullRequestDetailTests.response, to: $0) }) { _ in "gho_TEST" }
            .pullRequest(repository: "octo-org/app", number: 42)
        #expect(!original.viewerCanApplySuggestion && original.headRepository == nil, "a deleted fork, or no field")
    }
}
