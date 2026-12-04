import Foundation
@testable import GitHubAPI
import Synchronization
import Testing
@testable import AppState

/// M9 step 5, part two: review suggestions, read from comments and applied to the head's files.
@MainActor
@Suite struct ReviewSuggestionTests {
    @Test(arguments: [
        ("Rename it:\n```suggestion\nlet count = 1\n```", ["let count = 1"] as [String]?),
        ("```suggestion\r\n    indented()\r\n\tand tabbed\r\n```\r\nThanks!", ["    indented()", "\tand tabbed"]),
        ("````suggestion\n```swift\ninner fence\n```\n````", ["```swift", "inner fence", "```"]),
        ("~~~suggestion \nwith tildes\n~~~", ["with tildes"]),
        ("   ```suggestion\nindented fence\n   ```", ["indented fence"]),
        ("Delete these:\n```suggestion\n```", []),
        ("```swift\nnot a suggestion\n```", nil),
        ("```suggestions\nnot quite\n```", nil),
        ("```suggestion\none\n```\n```suggestion\ntwo\n```", nil),
        ("```suggestion\nnever closed", nil),
        ("    ```suggestion\nfour spaces is code\n    ```", nil),
        // Inside another fenced block, a suggestion fence is only an example.
        ("To suggest, write:\n```\n```suggestion\n```", nil),
        ("````markdown\n```suggestion\nfoo()\n```\n````", nil),
        ("``` `x` ```\n```\n```suggestion\nfoo()\n```", nil),
        ("Like this:\n```swift\nold()\n```\n```suggestion\nnew()\n```", ["new()"]),
        // Lines lose as many leading spaces as the fence has, as GitHub shows them.
        ("   ```suggestion\n   let x = 1\n     nested\n ```", ["let x = 1", "  nested"]),
    ])
    func aCommentsOneSuggestionBlockIsItsReplacement(_ body: String, _ replacement: [String]?) {
        #expect(ReviewSuggestion.replacement(in: body) == replacement)
    }

    static func thread(
        _ id: String, path: String = "a.swift", line: Int? = 3, startLine: Int? = nil, side: String = "RIGHT", startSide: String? = nil,
        resolved: Bool = false, outdated: Bool = false, bodies: [String] = ["```suggestion\nnew\n```"]
    ) -> PullRequestDetail.ReviewThread {
        PullRequestDetail.ReviewThread(
            id: id, path: path, line: line, startLine: startLine, side: side, isResolved: resolved, isOutdated: outdated,
            viewerCanResolve: true, viewerCanReply: true,
            comments: bodies.enumerated().map { index, body in
                .init(id: "\(id)-\(index)", author: "octo", authorAvatarURL: nil, body: body, bodyHTML: "", createdAt: .now)
            },
            startSide: startSide
        )
    }

    @Test func onlyCurrentThreadsOnTheNewSideOfferTheirSuggestions() {
        var hidden = Self.thread("hidden")
        hidden.comments[0].isMinimized = true
        let threads = [
            Self.thread("single"),
            Self.thread("range", line: 9, startLine: 7, startSide: "RIGHT"),
            Self.thread("two", bodies: ["```suggestion\nfirst\n```", "No, rather:\n```suggestion\nsecond\n```", "plain reply"]),
            Self.thread("resolved", resolved: true),
            Self.thread("outdated", outdated: true),
            Self.thread("old side", side: "LEFT"),
            Self.thread("both sides", line: 9, startLine: 7, startSide: "LEFT"),
            Self.thread("file", line: nil),
            hidden,
        ]

        let suggestions = ReviewSuggestion.applicable(in: threads)

        #expect(suggestions.map(\.id) == ["single-0", "range-0", "two-0", "two-1"])
        #expect(suggestions.map(\.lines) == [3...3, 7...9, 3...3, 3...3])
        #expect(suggestions[3].replacement == ["second"])
        #expect(suggestions[2].overlaps(suggestions[3]), "one thread's lines")
    }

    static func suggestion(_ id: String, path: String = "a.swift", _ lines: ClosedRange<Int>, _ replacement: [String]) -> ReviewSuggestion {
        ReviewSuggestion(id: id, threadID: "T-\(id)", path: path, lines: lines, replacement: replacement, author: "octo", copilotSeverity: nil, canResolveThread: true)
    }

    @Test func eachFileChangesFromItsEndUpKeepingItsLineEndings() throws {
        let texts = [
            "a.swift": "one\ntwo\nthree\nfour\nfive\n",
            "b.txt": "alpha\r\nbeta\r\ngamma",
        ]
        let suggestions = [
            Self.suggestion("1", 1...1, ["ONE", "ONE AND A HALF"]),
            Self.suggestion("2", 4...5, []),
            Self.suggestion("3", path: "b.txt", 2...3, ["BETA", "GAMMA"]),
        ]

        let changed = try ReviewSuggestion.apply(suggestions, to: texts)

        #expect(changed == [
            "a.swift": "ONE\nONE AND A HALF\ntwo\nthree\n",
            "b.txt": "alpha\r\nBETA\r\nGAMMA",
        ])
    }

    /// A line's ending belongs to it: the last new line takes the last old one's, none at the end of a file without a
    /// final newline, and deleting a file's last line leaves the line before it as it was.
    @Test func theLastLineOfAFileKeepsItsOwnEnding() throws {
        let texts = ["lf.txt": "x\ny", "crlf.txt": "x\r\ny", "one.txt": "only"]
        let deleted = try ReviewSuggestion.apply([
            Self.suggestion("1", path: "lf.txt", 2...2, []),
            Self.suggestion("2", path: "crlf.txt", 2...2, []),
            Self.suggestion("3", path: "one.txt", 1...1, ["first", "second"]),
        ], to: texts)
        #expect(deleted == ["lf.txt": "x\n", "crlf.txt": "x\r\n", "one.txt": "first\nsecond"])
    }

    @Test func overlapsLinesThatAreGoneAndUnreadableFilesAreRefused() {
        let texts = ["a.swift": "one\ntwo\nthree\n"]
        #expect(throws: ReviewSuggestion.ApplyError.overlap("a.swift")) {
            try ReviewSuggestion.apply([Self.suggestion("1", 1...2, ["x"]), Self.suggestion("2", 2...3, ["y"])], to: texts)
        }
        #expect(throws: ReviewSuggestion.ApplyError.changed("a.swift")) {
            try ReviewSuggestion.apply([Self.suggestion("1", 3...4, ["x"])], to: texts)
        }
        #expect(throws: ReviewSuggestion.ApplyError.unreadable("b.png")) {
            try ReviewSuggestion.apply([Self.suggestion("1", path: "b.png", 1...1, ["x"])], to: texts)
        }
    }

    /// The suggestions are committed on the head the pull request loaded with, their threads resolved, and the detail read
    /// again. When the branch moved or the lines are gone, nothing is committed or resolved, and the detail is read again
    /// so the next try uses the new head.
    @Test func theStoreCommitsOnTheHeadThenResolvesTheThreads() async throws {
        let refuse = Mutex(false)
        // The file's text and its blob ID (`git hash-object`).
        let file = Mutex(("let a = 1\\nlet b = 2\\n", "401558beba8471ad76a634ee9d412a1b721dfaf5"))
        let sent = Mutex<[Data]>([])
        func bodies() -> [[String: Any]] {
            sent.withLock { $0 }.map { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] ?? [:] }
        }
        let transport = FakeHTTPTransport { request in
            let data = request.httpBody ?? Data()
            let query = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["query"] as? String ?? ""
            sent.withLock { $0.append(data) }
            let reply: String
            if query.contains("query FileTexts") {
                let (text, oid) = file.withLock { $0 }
                reply = #"{"data":{"repository":{"object":{"f0":{"mode":33188,"object":{"oid":""# + oid + #"","text":""# + text
                    + #"","isBinary":false,"isTruncated":false}}}}}}"#
            } else if query.contains("createCommitOnBranch") {
                // GitHub's answer when the branch no longer points at expectedHeadOid, as recorded on 2026-12-04.
                reply = refuse.withLock { $0 }
                    ? #"{"data":{"createCommitOnBranch":null},"errors":[{"type":"STALE_DATA","path":["createCommitOnBranch"],"message":"Expected branch to point to \"abc\" but it did not.  Pull and try again."}]}"#
                    : #"{"data":{"createCommitOnBranch":{"commit":{"oid":"c0ffee"}}}}"#
            } else if query.contains("resolveReviewThread") {
                reply = #"{"data":{"resolveReviewThread":{"thread":{"id":"T_1","isResolved":true}}}}"#
            } else {
                reply = PullRequestStoreTests.detail
                    .replacingOccurrences(of: #""headRefOid":"abc""#, with: #""headRefOid":"abc","headRepository":{"nameWithOwner":"octo-fork/app"},"viewerCanApplySuggestion":true"#)
            }
            return HTTPURLResponse.reply(200, reply, to: request)
        }
        let store = PullRequestStore(summary: pullRequest("PR_1"), client: GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" })
        await store.load()
        let suggestion = ReviewSuggestion(id: "C_1", threadID: "T_1", path: "a.swift", lines: 2...2, replacement: ["let b = 3"], author: "octo", copilotSeverity: nil, canResolveThread: true)

        #expect(await store.applySuggestions([suggestion], headline: "Apply suggestions from code review"))

        let sentBodies = bodies()
        let texts = try #require(sentBodies.first { ($0["query"] as? String)?.contains("query FileTexts") == true })
        let textVariables = texts["variables"] as? [String: Any]
        #expect(textVariables?["commit"] as? String == "abc" && textVariables?["p0"] as? String == "a.swift", "the file at the loaded head")
        let commit = try #require(sentBodies.first { ($0["query"] as? String)?.contains("createCommitOnBranch") == true })
        let input = try #require((commit["variables"] as? [String: Any])?["input"] as? [String: Any])
        #expect(input["expectedHeadOid"] as? String == "abc")
        #expect(input["branch"] as? [String: String] == ["repositoryNameWithOwner": "octo-fork/app", "branchName": "f"])
        #expect(input["message"] as? [String: String] == ["headline": "Apply suggestions from code review"])
        let additions = try #require((input["fileChanges"] as? [String: Any])?["additions"] as? [[String: String]])
        #expect(additions == [["path": "a.swift", "contents": Data("let a = 1\nlet b = 3\n".utf8).base64EncodedString()]])
        #expect(sentBodies.contains { ($0["query"] as? String)?.contains("resolveReviewThread") == true })
        #expect(sentBodies.filter { ($0["query"] as? String)?.contains("query PullRequestDetail") == true }.count == 2, "read again")
        #expect(store.actionError == nil)

        refuse.withLock { $0 = true }
        sent.withLock { $0 = [] }
        #expect(!(await store.applySuggestions([suggestion], headline: "Apply")))
        #expect(store.actionError == ReviewSuggestion.ApplyError.branchMoved("f").errorDescription)
        #expect(!bodies().contains { ($0["query"] as? String)?.contains("resolveReviewThread") == true })
        #expect(bodies().contains { ($0["query"] as? String)?.contains("query PullRequestDetail") == true }, "read again")

        file.withLock { $0 = ("let a = 1\\n", "67bbe3ba8e768c60a01fd1ece2faa2a3b5791f69") }
        sent.withLock { $0 = [] }
        #expect(!(await store.applySuggestions([suggestion], headline: "Apply")))
        #expect(store.actionError == ReviewSuggestion.ApplyError.changed("a.swift").errorDescription)
        #expect(!bodies().contains { ($0["query"] as? String)?.contains("createCommitOnBranch") == true })
        #expect(bodies().contains { ($0["query"] as? String)?.contains("query PullRequestDetail") == true }, "read again")
    }
}
