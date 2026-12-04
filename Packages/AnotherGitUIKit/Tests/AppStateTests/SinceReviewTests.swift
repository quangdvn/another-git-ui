import Foundation
import GitHubAPI
import Synchronization
import Testing
@testable import AppState

/// M9 step 3: what changed since the viewer's last review.
@MainActor
@Suite struct SinceReviewTests {
    static func file(_ path: String) -> PullRequestFile {
        PullRequestFile(path: path, previousPath: nil, status: "modified", additions: 1, deletions: 1, hunks: [])
    }

    /// A commit and its parents; by default the one listed before it, as on a straight branch.
    static func commit(_ sha: String, parents: [String]) -> PullRequestCommit {
        PullRequestCommit(sha: sha, parents: parents)
    }

    /// A straight line of commits, each the parent of the next, with `merges` merging in `base`.
    static func line(_ shas: [String], merges: Set<String> = []) -> [PullRequestCommit] {
        shas.enumerated().map { index, sha in
            let parent = index == 0 ? "base" : shas[index - 1]
            return commit(sha, parents: merges.contains(sha) ? [parent, "base-tip"] : [parent])
        }
    }

    @Test func withOnlyCommitsAddedTheComparisonIsWhatChanged() async throws {
        let comparison = GitHubComparison(status: .ahead, aheadBy: 2, files: [Self.file("a.swift"), Self.file("b.swift")])

        let changes = try await ChangesSinceReview.make(
            reviewed: "r", commits: Self.line(["o", "r", "c1", "c2"]), comparison: comparison
        ) { _ in Issue.record("no commit's files are needed"); return [] }

        #expect(changes == .files([Self.file("a.swift"), Self.file("b.swift")], baseMerged: false))
    }

    @Test func afterMergingTheBaseOnlyTheOtherCommitsFilesShow() async throws {
        let comparison = GitHubComparison(status: .ahead, aheadBy: 40, files: [Self.file("a.swift"), Self.file("base.swift"), Self.file("c.swift")])
        let asked = Mutex<[String]>([])

        let changes = try await ChangesSinceReview.make(
            reviewed: "r", commits: Self.line(["o", "r", "c1", "m", "c2"], merges: ["m"]),
            comparison: comparison
        ) { sha in
            asked.withLock { $0.append(sha) }
            return sha == "c1" ? ["a.swift"] : ["c.swift", "reverted.swift"]
        }

        #expect(changes == .files([Self.file("a.swift"), Self.file("c.swift")], baseMerged: true))
        #expect(asked.withLock { $0 } == ["c1", "c2"], "not the merge's, nor those before the review")
    }

    @Test func aRewrittenBranchCantBeToldApart() async throws {
        let comparison = GitHubComparison(status: .ahead, aheadBy: 1, files: [Self.file("a.swift")])
        let gone = try await ChangesSinceReview.make(reviewed: "r", commits: Self.line(["x", "y"]), comparison: comparison) { _ in [] }
        #expect(gone == .unavailable(.rewritten), "the reviewed commit was pushed away")

        let diverged = GitHubComparison(status: .diverged, aheadBy: 1, files: [Self.file("a.swift")])
        let apart = try await ChangesSinceReview.make(reviewed: "r", commits: Self.line(["r", "y"]), comparison: diverged) { _ in [] }
        #expect(apart == .unavailable(.rewritten))
    }

    @Test func aComparisonCutAtGitHubsLimitCantBeTrustedToHaveEverything() async throws {
        let full = (0..<GitHubComparison.fileLimit).map { Self.file("f\($0).swift") }
        let cut = GitHubComparison(status: .ahead, aheadBy: 9_000, files: full)

        let plain = try await ChangesSinceReview.make(reviewed: "r", commits: Self.line(["r", "c"]), comparison: cut) { _ in [] }
        #expect(plain == .unavailable(.tooManyFiles))

        let merged = Self.line(["r", "m", "c"], merges: ["m"])
        let missing = try await ChangesSinceReview.make(reviewed: "r", commits: merged, comparison: cut) { _ in ["f1.swift", "beyond.swift"] }
        #expect(missing == .unavailable(.tooManyFiles), "one of the author's files may be past the cut")

        let listed = try await ChangesSinceReview.make(reviewed: "r", commits: merged, comparison: cut) { _ in ["f1.swift"] }
        #expect(listed == .files([Self.file("f1.swift")], baseMerged: true))
    }

    /// From the code review: GitHub lists a pull request's commits by date, not by ancestry, so a commit merged in from
    /// another branch can be listed before the reviewed one without the review having seen it.
    @Test func sinceIsWhatTheReviewedCommitDoesntContainNotWhatsListedAfterIt() async throws {
        let commits = [
            Self.commit("a", parents: ["base"]),
            Self.commit("x", parents: ["base"]),
            Self.commit("r", parents: ["a"]),
            Self.commit("m", parents: ["r", "x"]),
            Self.commit("u", parents: ["m", "base-tip"]),
            Self.commit("c", parents: ["u"]),
        ]
        let comparison = GitHubComparison(status: .ahead, aheadBy: 4, files: [Self.file("x.swift"), Self.file("from-base.swift"), Self.file("c.swift")])
        let asked = Mutex<[String]>([])

        let changes = try await ChangesSinceReview.make(reviewed: "r", commits: commits, comparison: comparison) { sha in
            asked.withLock { $0.append(sha) }
            return ["\(sha).swift"]
        }

        #expect(changes == .files([Self.file("x.swift"), Self.file("c.swift")], baseMerged: true))
        #expect(asked.withLock { $0 }.sorted() == ["c", "x"], "not the reviewed commit's ancestors, nor the merges")
    }

    /// A merge of the pull request's own commits, as `git pull` makes, brings nothing from the base: what's compared is
    /// all the author's, and the note about the base would be wrong.
    @Test func aMergeOfThePullRequestsOwnCommitsIsntTheBase() async throws {
        let commits = [
            Self.commit("r", parents: ["base"]),
            Self.commit("theirs", parents: ["r"]),
            Self.commit("mine", parents: ["r"]),
            Self.commit("m", parents: ["mine", "theirs"]),
        ]
        let comparison = GitHubComparison(status: .ahead, aheadBy: 3, files: [Self.file("a.swift"), Self.file("b.swift")])

        let changes = try await ChangesSinceReview.make(reviewed: "r", commits: commits, comparison: comparison) { _ in
            Issue.record("no commit's files are needed")
            return []
        }

        #expect(changes == .files([Self.file("a.swift"), Self.file("b.swift")], baseMerged: false))
    }

    /// From the code review: a file the base renamed through the merge is the author's change under its new name.
    @Test func aFileTheMergeRenamedIsStillTheAuthors() async throws {
        let renamed = PullRequestFile(path: "lib/a.c", previousPath: "src/a.c", status: "renamed", additions: 1, deletions: 0, hunks: [])
        let cut = (0..<(GitHubComparison.fileLimit - 1)).map { Self.file("f\($0).c") } + [renamed]
        let merged = Self.line(["r", "c", "m"], merges: ["m"])

        let changes = try await ChangesSinceReview.make(
            reviewed: "r", commits: merged, comparison: GitHubComparison(status: .ahead, aheadBy: 2, files: [renamed, Self.file("base.c")])
        ) { _ in ["src/a.c"] }
        #expect(changes == .files([renamed], baseMerged: true))

        let alsoCut = try await ChangesSinceReview.make(reviewed: "r", commits: merged, comparison: GitHubComparison(status: .ahead, aheadBy: 2, files: cut)) { _ in ["src/a.c"] }
        #expect(alsoCut == .files([renamed], baseMerged: true), "its old name counts as listed")
    }

    /// A commit's files come 300 to a page, like a comparison's, so a full page may leave some out.
    @Test func aCommitWithAFullPageOfFilesCantBeTrustedToHaveEverything() async throws {
        let changes = try await ChangesSinceReview.make(
            reviewed: "r", commits: Self.line(["r", "c", "m"], merges: ["m"]), comparison: GitHubComparison(status: .ahead, aheadBy: 2, files: [Self.file("f0.c")])
        ) { _ in (0..<GitHubComparison.fileLimit).map { "f\($0).c" } }

        #expect(changes == .unavailable(.tooManyFiles))
    }

    /// From the code review: a side line started from a newer base brings the base's changes in through its first
    /// commit's parent, though the merge that joins it has only the pull request's commits as parents.
    @Test func aSideLineFromANewerBaseBringsTheBase() async throws {
        let commits = [
            Self.commit("p1", parents: ["base-old"]),
            Self.commit("r", parents: ["p1"]),
            Self.commit("x1", parents: ["base-new"]),
            Self.commit("x2", parents: ["x1"]),
            Self.commit("j", parents: ["r", "x2"]),
        ]
        let comparison = GitHubComparison(status: .ahead, aheadBy: 3, files: [Self.file("x1.swift"), Self.file("from-base.swift"), Self.file("x2.swift")])

        let changes = try await ChangesSinceReview.make(reviewed: "r", commits: commits, comparison: comparison) { sha in ["\(sha).swift"] }

        #expect(changes == .files([Self.file("x1.swift"), Self.file("x2.swift")], baseMerged: true))
    }

    /// GitHub lists only a pull request's newest 250 commits (nodejs/node#65461: 250 of its 388, from both APIs), so a
    /// full list may leave out the reviewed commit, or commits of the author's from before the list starts.
    @Test func aFullListOfCommitsCantBeTrustedToHaveEverything() async throws {
        let shas = (0..<PullRequestCommit.listLimit).map { "c\($0)" }
        let comparison = GitHubComparison(status: .ahead, aheadBy: 400, files: [Self.file("a.swift")])

        let older = try await ChangesSinceReview.make(reviewed: "r", commits: Self.line(shas), comparison: comparison) { _ in [] }
        #expect(older == .unavailable(.tooManyCommits), "the review is further back than the list, not rewritten")

        let merged = try await ChangesSinceReview.make(
            reviewed: "c100", commits: Self.line(shas, merges: ["c200"]), comparison: comparison
        ) { _ in ["a.swift"] }
        #expect(merged == .unavailable(.tooManyCommits), "one of the author's commits may be before the list")

        let plain = try await ChangesSinceReview.make(reviewed: "c100", commits: Self.line(shas), comparison: comparison) { _ in [] }
        #expect(plain == .files([Self.file("a.swift")], baseMerged: false), "without a merge, the comparison is what changed")
    }

    /// The viewer reviewed twice, the base was merged in, and more commits came: Since my review starts at the second
    /// review, leaves the merge's files out, and reads again after a push.
    @Test func theStoreComparesFromTheLatestReviewAndAgainAfterAPush() async throws {
        let head = Mutex("h1")
        let paths = Mutex<[String]>([])
        let transport = FakeHTTPTransport { request in
            let path = request.url?.path ?? ""
            paths.withLock { $0.append(path) }
            let reply: String
            if path.hasSuffix("/graphql") {
                reply = PullRequestStoreTests.detail
                    .replacingOccurrences(of: #""headRefOid":"abc""#, with: #""headRefOid":"\#(head.withLock { $0 })""#)
                    .replacingOccurrences(of: #""latestReviews":{"nodes":[]}"#, with: #""latestReviews":{"nodes":[]},"viewerLatestReview":{"state":"COMMENTED","submittedAt":"2026-12-02T10:00:00Z","commit":{"oid":"r2"}}"#)
            } else if path.hasSuffix("/pulls/1/commits") {
                reply = #"[{"sha":"r1","parents":[{"sha":"b"}]},{"sha":"r2","parents":[{"sha":"r1"}]},{"sha":"m","parents":[{"sha":"r2"},{"sha":"base"}]},{"sha":"c3","parents":[{"sha":"m"}]}]"#
            } else if path.contains("/compare/") {
                reply = #"{"status":"ahead","ahead_by":12,"behind_by":0,"files":[{"filename":"a.swift","status":"modified","additions":1,"deletions":0,"patch":"@@ -1 +1,2 @@\n a\n+b"},{"filename":"from-base.swift","status":"added","additions":3,"deletions":0}]}"#
            } else if path.hasSuffix("/commits/c3") {
                reply = #"{"sha":"c3","files":[{"filename":"a.swift"}]}"#
            } else {
                reply = "{}"
            }
            return HTTPURLResponse.reply(200, reply, to: request)
        }
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let store = PullRequestStore(summary: pullRequest("PR_1"), client: client)
        await store.load()
        #expect(store.reviewedCommit == "r2")

        await store.loadSinceReview()

        guard case .files(let files, let baseMerged) = store.changesSinceReview else {
            Issue.record("expected files, got \(String(describing: store.changesSinceReview))")
            return
        }
        #expect(files.map(\.path) == ["a.swift"])
        #expect(files.first?.hunks?.first?.lines.count == 2)
        #expect(baseMerged)
        #expect(paths.withLock { $0 }.contains("/repos/octo-org/app/compare/r2...h1"))
        #expect(!paths.withLock { $0 }.contains("/repos/octo-org/app/commits/m"))

        head.withLock { $0 = "h2" }
        await store.load()
        #expect(store.changesSinceReview == nil, "read for the old head")
        await store.loadSinceReview()
        #expect(paths.withLock { $0 }.contains("/repos/octo-org/app/compare/r2...h2"))
        #expect(store.changesSinceReview != nil)
    }

    /// From the code review: a load for an older head, or one whose task was cancelled, mustn't stop the one for the
    /// head now, which the Files tab waits for.
    @Test func aLoadStartedWhileAnotherRunsStillLands() async throws {
        let head = Mutex("h1")
        let held = HeldRequests()
        let transport = FakeHTTPTransport { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/graphql") {
                return HTTPURLResponse.reply(200, PullRequestStoreTests.detail
                    .replacingOccurrences(of: #""headRefOid":"abc""#, with: #""headRefOid":"\#(head.withLock { $0 })""#)
                    .replacingOccurrences(of: #""latestReviews":{"nodes":[]}"#, with: #""latestReviews":{"nodes":[]},"viewerLatestReview":{"state":"COMMENTED","submittedAt":null,"commit":{"oid":"r"}}"#), to: request)
            }
            if path.hasSuffix("/pulls/1/commits") {
                return HTTPURLResponse.reply(200, #"[{"sha":"r","parents":[{"sha":"b"}]},{"sha":"h1","parents":[{"sha":"r"}]},{"sha":"h2","parents":[{"sha":"h1"}]}]"#, to: request)
            }
            return try await held.hold(request)
        }
        let store = PullRequestStore(summary: pullRequest("PR_1"), client: GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" })
        await store.load()
        let compare = #"{"status":"ahead","ahead_by":1,"files":[{"filename":"a.swift","status":"modified","additions":1,"deletions":0}]}"#

        // A push lands while the first head is read.
        let first = Task { await store.loadSinceReview() }
        await Self.wait { held.paths.count == 1 }
        head.withLock { $0 = "h2" }
        await store.load()
        let second = Task { await store.loadSinceReview() }
        await Self.wait { held.paths.count == 2 }
        try #require(held.paths == ["/repos/octo-org/app/compare/r...h1", "/repos/octo-org/app/compare/r...h2"])
        held.answer(1, compare)
        await second.value
        held.answer(0, compare)
        await first.value
        #expect(store.changesSinceReview != nil)
        #expect(!store.isLoadingSinceReview)

        // A load cancelled while another starts for the same head, as when the switch goes off and on.
        head.withLock { $0 = "h3" }
        await store.load()
        let cancelled = Task { await store.loadSinceReview() }
        await Self.wait { held.paths.count == 3 }
        let again = Task { await store.loadSinceReview() }
        await Self.wait { held.paths.count == 4 }
        try #require(held.paths.count == 4)
        held.fail(2, URLError(.cancelled))
        await cancelled.value
        held.answer(3, compare)
        await again.value
        #expect(store.changesSinceReview != nil)
        #expect(!store.isLoadingSinceReview)
    }

    static func wait(until condition: () -> Bool) async {
        var tries = 0
        while !condition(), tries < 2_000 {
            tries += 1
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    @Test func thereIsNothingSinceAReviewOfTheHeadOrOneNotSubmitted() async throws {
        for (state, commit) in [("COMMENTED", "abc"), ("PENDING", "old")] {
            let transport = FakeHTTPTransport { request in
                HTTPURLResponse.reply(200, PullRequestStoreTests.detail.replacingOccurrences(
                    of: #""latestReviews":{"nodes":[]}"#,
                    with: #""latestReviews":{"nodes":[]},"viewerLatestReview":{"state":"\#(state)","submittedAt":null,"commit":{"oid":"\#(commit)"}}"#
                ), to: request)
            }
            let store = PullRequestStore(summary: pullRequest("PR_1"), client: GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" })
            await store.load()
            #expect(store.detail?.viewerLatestReview?.state == state)
            #expect(store.reviewedCommit == nil)
        }
    }
}

/// Answers each held request when a test says, so loads can overlap.
final class HeldRequests: Sendable {
    private let calls = Mutex<[(request: URLRequest, continuation: CheckedContinuation<(Data, HTTPURLResponse), any Error>?)]>([])

    func hold(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            calls.withLock { $0.append((request, continuation)) }
        }
    }

    var paths: [String] {
        calls.withLock { $0.map { $0.request.url?.path ?? "" } }
    }

    func answer(_ call: Int, _ body: String) {
        let (request, continuation) = take(call)
        continuation?.resume(returning: HTTPURLResponse.reply(200, body, to: request))
    }

    func fail(_ call: Int, _ error: any Error) {
        take(call).continuation?.resume(throwing: error)
    }

    private func take(_ call: Int) -> (request: URLRequest, continuation: CheckedContinuation<(Data, HTTPURLResponse), any Error>?) {
        calls.withLock { calls in
            defer { calls[call].continuation = nil }
            return (calls[call].request, calls[call].continuation)
        }
    }
}
