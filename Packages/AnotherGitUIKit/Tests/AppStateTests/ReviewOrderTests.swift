import Foundation
import GitHubAPI
import Synchronization
import Testing
@testable import AppState

/// M9 step 4: the order to review a pull request's files in, and why each is where it is.
@MainActor
@Suite struct ReviewOrderTests {
    static func file(_ path: String, _ added: Int, _ deleted: Int = 0, renamedFrom: String? = nil) -> PullRequestFile {
        PullRequestFile(
            path: path, previousPath: renamedFrom, status: renamedFrom == nil ? "modified" : "renamed",
            additions: added, deletions: deleted, hunks: []
        )
    }

    struct AttributesCase: Sendable, CustomTestStringConvertible {
        var text: String
        var path: String
        var isGenerated: Bool?
        var testDescription: String { "\(path) with \(text.debugDescription)" }
    }

    /// Patterns from kubernetes/kubernetes's .gitattributes, git's rules for slashes and `**`, and linguist's values.
    @Test(arguments: [
        AttributesCase(text: "**/zz_generated.*.go linguist-generated=true", path: "pkg/apis/core/zz_generated.deepcopy.go", isGenerated: true),
        AttributesCase(text: "**/zz_generated.*.go linguist-generated=true", path: "zz_generated.conversion.go", isGenerated: true),
        AttributesCase(text: "api/openapi-spec/*.json linguist-generated=true", path: "api/openapi-spec/swagger.json", isGenerated: true),
        AttributesCase(text: "api/openapi-spec/*.json linguist-generated=true", path: "api/openapi-spec/v3/apis.json", isGenerated: nil),
        AttributesCase(text: "api/openapi-spec/**/*.json linguist-generated=true", path: "api/openapi-spec/v3/apis.json", isGenerated: true),
        AttributesCase(text: "staging/**/go.sum linguist-generated=true", path: "staging/src/k8s.io/api/go.sum", isGenerated: true),
        AttributesCase(text: "*.pb.go linguist-generated", path: "a/b/c.pb.go", isGenerated: true),
        AttributesCase(text: "/schema.json linguist-generated", path: "schema.json", isGenerated: true),
        AttributesCase(text: "/schema.json linguist-generated", path: "web/schema.json", isGenerated: nil),
        AttributesCase(text: "docs/ linguist-generated", path: "docs/index.md", isGenerated: nil),
        AttributesCase(text: "docs/** linguist-generated", path: "docs/api/index.md", isGenerated: true),
        AttributesCase(text: "*.snap\tlinguist-generated=yes", path: "a.snap", isGenerated: true),
        AttributesCase(text: "*.go linguist-generated\nmain.go -linguist-generated", path: "main.go", isGenerated: false),
        AttributesCase(text: "*.go linguist-generated\nmain.go linguist-generated=false", path: "main.go", isGenerated: false),
        AttributesCase(text: "*.go linguist-generated\nmain.go !linguist-generated", path: "main.go", isGenerated: nil),
        AttributesCase(text: "# *.go linguist-generated\n[attr]gen linguist-generated\n*.go text eol=lf", path: "main.go", isGenerated: nil),
    ])
    func gitAttributesFollowGitsPatterns(_ test: AttributesCase) {
        #expect(GitAttributes(test.text).isGenerated(test.path) == test.isGenerated)
    }

    /// From the code review: the head's .gitattributes is the pull request author's, and patterns of many `**` made
    /// matching backtrack, for seconds a file, then minutes. Matching now takes time in step with the pattern and path.
    @Test func aPullRequestsOwnAttributesCantMakeMatchingBacktrack() {
        let stars = GitAttributes(String(repeating: "**/", count: 40) + "x linguist-generated")
        let alternating = GitAttributes(String(repeating: "**/a/", count: 12) + "b linguist-generated")
        let started = ContinuousClock.now

        #expect(stars.isGenerated("src/main/java/com/example/Foo.java") == nil)
        #expect(stars.isGenerated("src/main/java/x") == true)
        #expect(alternating.isGenerated(String(repeating: "a/", count: 24) + "c") == nil)
        #expect(alternating.isGenerated(String(repeating: "a/", count: 24) + "b") == true)

        #expect(ContinuousClock.now - started < .milliseconds(500))
    }

    /// Matching is linear, but its work grows with the rules, the files, the patterns' parts and lengths, and the
    /// paths' depth and names, and the author can raise every one. From the code review: long parts against long names
    /// make each `fnmatch` slow, while the steps stay few (11.8 s in a Release build for this shape). The work is counted
    /// as it's done, and past about a second's worth the .gitattributes is left out, and known names decide.
    @Test func aGitAttributesTooCostlyToMatchIsLeftOut() {
        let slow = "**/*" + String(repeating: "a", count: 120) + "b/"
        let hostile = Array(repeating: String(repeating: slow, count: 14) + "**/zz/* linguist-generated", count: 20)
        let attributes = GitAttributes((["*.go -linguist-generated"] + hostile).joined(separator: "\n"))
        let folders = Array(repeating: String(repeating: "a", count: 240) + "b", count: 15).joined(separator: "/")
        let deep = (0..<100).map { Self.file("\(folders)/c\($0).pb.go", 1) }
        let started = ContinuousClock.now

        let entries = ReviewOrder.make(deep, attributes: attributes, openPullRequests: nil, excluding: 1)

        #expect(ContinuousClock.now - started < .seconds(5))
        #expect(entries.allSatisfy { $0.kind == .generated }, "by the known name, not the file's `-linguist-generated`")
    }

    /// From the review's second look: each try of a part first scanned it for wildcards, uncharged, so a 1,000-byte
    /// part tried at 300 places ran 13.6 s in a Release build while charged at 1% of the budget. Parts are read once,
    /// with the file.
    @Test func aLongPartIsReadOnceNotAtEveryPlace() {
        let line = "**/" + String(repeating: "a", count: 1_000) + "*/*.pb.go linguist-generated"
        let attributes = GitAttributes((["*.go -linguist-generated"] + Array(repeating: line, count: 10)).joined(separator: "\n"))
        let folders = Array(repeating: "b", count: 300).joined(separator: "/")
        let files = (0..<100).map { Self.file("\(folders)/c\($0).pb.go", 1) }
        let started = ContinuousClock.now

        let entries = ReviewOrder.make(files, attributes: attributes, openPullRequests: nil, excluding: 1)

        #expect(ContinuousClock.now - started < .seconds(1))
        #expect(entries.allSatisfy { $0.kind == .code }, "the file's own `-linguist-generated`, matched in full")
    }

    /// From the review's second look: rules that don't mention the mark asked about were passed over free, so 50,000
    /// `linguist-vendored` lines after `* linguist-generated` ran 3.7 s while charged at 0.08%. Each mark keeps its rules.
    @Test func rulesForTheOtherMarkArentWalked() {
        let attributes = GitAttributes((["* linguist-generated"] + Array(repeating: "a linguist-vendored", count: 25_000)).joined(separator: "\n"))
        let files = (0..<1_000).map { Self.file("src/f\($0).swift", 1) }
        let started = ContinuousClock.now

        let entries = ReviewOrder.make(files, attributes: attributes, openPullRequests: nil, excluding: 1)

        #expect(ContinuousClock.now - started < .seconds(1))
        #expect(entries.allSatisfy { $0.kind == .generated })
    }

    /// A big repository's own rules stay well within the work counted: 100 of them against 3,000 files.
    @Test func manyOrdinaryRulesStillDecide() {
        let attributes = GitAttributes((0..<100).map { "dir\($0)/** linguist-generated" }.joined(separator: "\n"))
        let files = (0..<3_000).map { Self.file("dir\($0 % 100)/pkg/sub/x\($0).go", 1) }

        let entries = ReviewOrder.make(files, attributes: attributes, openPullRequests: nil, excluding: 1)

        #expect(entries.allSatisfy { $0.kind == .generated })
    }

    /// Git ignores an attributes line of 2,048 bytes or more, with a warning, and applies one of 2,047 (Apple Git 2.54,
    /// measured 2026-12-04).
    @Test func aLineGitIgnoresForItsLengthIsIgnored() {
        func line(_ length: Int) -> String {
            let rule = "*.go linguist-generated"
            return String(repeating: "*", count: length - rule.count) + rule
        }
        #expect(GitAttributes(line(2_047)).isGenerated("a.go") == true)
        #expect(GitAttributes(line(2_048)).isGenerated("a.go") == nil)
    }

    /// From the real run: in kubernetes/kubernetes#144662, 211 files under vendor/ came first as code, the biggest
    /// (17,233 lines) on top, ahead of the go.mod files that bumped them. linguist calls such folders vendored, and so
    /// does `linguist-vendored` in .gitattributes, which can also take the mark off.
    @Test func vendoredCodeGoesLastWithGeneratedFiles() {
        let files = [
            Self.file("vendor/go.opentelemetry.io/otel/semconv/attribute_group.go", 17_233),
            Self.file("go.mod", 2, 2),
            Self.file("web/node_modules/left-pad/index.js", 40),
            Self.file("third_party/abseil/strings.cc", 30),
            Self.file("dist/index.js", 900),
            Self.file("lib/copied/parser.c", 20),
            Self.file("vendor/ours/patch.go", 10),
            Self.file("src/vendor_info.go", 3),
            Self.file("vendor/golang.org/x/sys/unix/syscall_test.go", 5),
        ]
        let attributes = GitAttributes("vendor/ours/** -linguist-vendored\nlib/copied/** linguist-vendored\n")

        let entries = ReviewOrder.make(files, attributes: attributes, openPullRequests: nil, excluding: 1)

        #expect(entries.map(\.file.path) == [
            "vendor/ours/patch.go", "go.mod", "src/vendor_info.go",
            "vendor/go.opentelemetry.io/otel/semconv/attribute_group.go", "dist/index.js", "web/node_modules/left-pad/index.js",
            "third_party/abseil/strings.cc", "lib/copied/parser.c", "vendor/golang.org/x/sys/unix/syscall_test.go",
        ])
        #expect(entries.map(\.reason) == [nil, nil, nil] + Array(repeating: "vendored", count: 6))
    }

    /// The Files tab orders off the main actor and drops an order its task no longer wants: a cancelled one stops
    /// at the next file and gives nothing back.
    @Test func aCancelledOrderingStopsAndGivesNothingBack() async {
        let files = (0..<2_000).map { Self.file("Sources/F\($0).swift", $0) }

        let ordered = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await ReviewOrder.ordered(files, attributes: nil, openPullRequests: nil, excluding: 1)
        }.value

        #expect(ordered == nil)
        #expect(await ReviewOrder.ordered(files, attributes: nil, openPullRequests: nil, excluding: 1)?.count == 2_000)
    }

    @Test func codeComesFirstByItsSizeThenTestsThenGeneratedFilesAndLockfiles() {
        let files = [
            Self.file("Package.resolved", 40, 30),
            Self.file("Sources/App/Small.swift", 2, 1),
            Self.file("Sources/App/Big.swift", 100, 20),
            Self.file("Tests/AppTests/BigTests.swift", 300),
            Self.file("api/types.go", 5),
            Self.file("web/app.min.js", 900),
            Self.file("README.md", 3),
            Self.file("src/user.test.ts", 10),
        ]

        let entries = ReviewOrder.make(files, attributes: GitAttributes("api/types.go linguist-generated\n"), openPullRequests: nil, excluding: 1)

        #expect(entries.map(\.file.path) == [
            "Sources/App/Big.swift", "README.md", "Sources/App/Small.swift",
            "Tests/AppTests/BigTests.swift", "src/user.test.ts",
            "web/app.min.js", "Package.resolved", "api/types.go",
        ])
        #expect(entries.map(\.reason) == [nil, nil, nil, "test", "test", "generated", "lockfile", "generated"])
    }

    @Test func gitAttributesOverrideTheKnownNames() {
        let attributes = GitAttributes("*.min.js -linguist-generated\nvendor/** linguist-generated\n")
        #expect(ReviewOrder.kind(of: "web/app.min.js", attributes: nil) == .generated)
        #expect(ReviewOrder.kind(of: "web/app.min.js", attributes: attributes) == .code)
        #expect(ReviewOrder.kind(of: "vendor/lib/x.go", attributes: attributes) == .generated)
    }

    @Test func aFileOtherOpenPullRequestsChangeSaysHowMany() {
        let open = OpenPullRequestPaths(byNumber: [
            1: ["Sources/A.swift"],
            2: ["Sources/A.swift", "Tests/ATests.swift", "Sources/A.swift"],
            3: ["Sources/A.swift", "Sources/Old.swift"],
        ])
        let files = [
            Self.file("Sources/A.swift", 1), Self.file("Tests/ATests.swift", 1),
            Self.file("Sources/New.swift", 1, renamedFrom: "Sources/Old.swift"), Self.file("Sources/B.swift", 1),
        ]

        let entries = ReviewOrder.make(files, attributes: nil, openPullRequests: open, excluding: 1)

        #expect(Dictionary(uniqueKeysWithValues: entries.map { ($0.file.path, $0.reason) }) == [
            "Sources/A.swift": "touched by 2 open PRs",
            "Tests/ATests.swift": "test · touched by 1 open PR",
            "Sources/New.swift": "touched by 1 open PR",
            "Sources/B.swift": nil,
        ])
    }

    @Test(arguments: [
        ("Tests/AppTests/StoreTests.swift", true), ("src/__tests__/a.ts", true), ("pkg/server_test.go", true),
        ("app/models/user_spec.rb", true), ("tests/test_api.py", true), ("test_api.py", true), ("src/a.spec.tsx", true),
        ("src/main/java/FooTest.java", true), ("e2e/login.ts", true),
        ("Sources/App/Latest.swift", false), ("src/contest.ts", false), ("src/testing-library.ts", false), ("attest/a.go", false),
    ])
    func testsAreKnownByTheirFolderOrName(_ path: String, _ isTest: Bool) {
        #expect(ReviewOrder.isTest(path) == isTest)
    }

    @Test func openPullRequestsAreReadOnceForTenMinutesAndAgainAfterAFailure() async throws {
        let clock = Mutex(ContinuousClock.now)
        let cache = OpenPullRequestsCache(now: { clock.withLock { $0 } })
        let reads = Mutex(0)
        let read: @Sendable () async throws -> OpenPullRequestPaths = {
            reads.withLock { $0 += 1 }
            return OpenPullRequestPaths(byNumber: [2: ["a.swift"]])
        }

        _ = try await cache.paths("github.com/o/r", read: read)
        _ = try await cache.paths("github.com/o/r", read: read)
        #expect(reads.withLock { $0 } == 1)
        _ = try await cache.paths("github.com/o/other", read: read)
        #expect(reads.withLock { $0 } == 2, "each repository has its own")

        clock.withLock { $0 += .seconds(601) }
        _ = try await cache.paths("github.com/o/r", read: read)
        #expect(reads.withLock { $0 } == 3, "read again after 10 minutes")

        clock.withLock { $0 += .seconds(601) }
        await #expect(throws: URLError.self) {
            try await cache.paths("github.com/o/r") {
                reads.withLock { $0 += 1 }
                throw URLError(.notConnectedToInternet)
            }
        }
        _ = try await cache.paths("github.com/o/r", read: read)
        #expect(reads.withLock { $0 } == 5, "a failure isn't kept")
    }

    @Test func pullRequestsOpenedTogetherShareOneRead() async throws {
        let cache = OpenPullRequestsCache()
        let reads = Mutex(0)
        let (gate, opening) = AsyncStream<Void>.makeStream()
        let read: @Sendable () async throws -> OpenPullRequestPaths = {
            reads.withLock { $0 += 1 }
            for await _ in gate {
                break
            }
            return OpenPullRequestPaths(byNumber: [2: ["a.swift"]])
        }

        async let first = cache.paths("github.com/o/r", read: read)
        async let second = cache.paths("github.com/o/r", read: read)
        for _ in 0..<20 {
            await Task.yield()
        }
        opening.yield()

        #expect(try await first == second)
        #expect(reads.withLock { $0 } == 1)
    }

    /// The head's .gitattributes is read once for each head; the open pull requests once for the repository, whichever
    /// of its pull requests asks.
    @Test func theStoreReadsTheHeadsAttributesAndSharesTheOpenPullRequests() async throws {
        let head = Mutex("h1")
        let asked = Mutex<[String]>([])
        let transport = FakeHTTPTransport { request in
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
            let query = body["query"] as? String ?? ""
            let reply: String
            if query.contains("GitAttributes") {
                let expression = (body["variables"] as? [String: Any])?["expression"] as? String ?? ""
                asked.withLock { $0.append(expression) }
                reply = #"{"data":{"repository":{"file":{"text":"gen/** linguist-generated\n","isBinary":false}}}}"#
            } else if query.contains("OpenPullRequestPaths") {
                asked.withLock { $0.append("open") }
                reply = #"{"data":{"repository":{"pullRequests":{"nodes":[{"number":1,"files":{"nodes":[{"path":"a.swift"}]}},{"number":5,"files":{"nodes":[{"path":"a.swift"}]}}]}},"rateLimit":{"cost":1}}}"#
            } else {
                reply = PullRequestStoreTests.detail.replacingOccurrences(of: #""headRefOid":"abc""#, with: #""headRefOid":"\#(head.withLock { $0 })""#)
            }
            return HTTPURLResponse.reply(200, reply, to: request)
        }
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let cache = OpenPullRequestsCache()
        let store = PullRequestStore(summary: pullRequest("PR_1"), client: client, openPullRequestsCache: cache)
        await store.load()
        let before = store.reviewOrderKey

        await store.loadReviewOrder()

        #expect(store.reviewOrderKey != before)
        let entries = ReviewOrder.make(
            [Self.file("gen/api.go", 50), Self.file("a.swift", 1)], attributes: store.gitAttributes, openPullRequests: store.openPullRequests,
            excluding: store.summary.number
        )
        #expect(entries.map(\.reason) == ["touched by 1 open PR", "generated"], "its own pull request isn't counted")

        let other = PullRequestStore(summary: pullRequest("PR_2"), client: client, openPullRequestsCache: cache)
        await other.load()
        await other.loadReviewOrder()
        #expect(asked.withLock { $0 }.sorted() == ["h1:.gitattributes", "h1:.gitattributes", "open"])

        head.withLock { $0 = "h2" }
        await store.load()
        #expect(store.gitAttributes == nil, "read for the old head")
        await store.loadReviewOrder()
        #expect(asked.withLock { $0 }.filter { $0 != "open" } == ["h1:.gitattributes", "h1:.gitattributes", "h2:.gitattributes"])
    }
}
