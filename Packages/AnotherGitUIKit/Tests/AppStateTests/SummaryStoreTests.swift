import Foundation
import Diff
import GHAuth
import GitEngine
import GitHubAPI
import Shell
import Summaries
import Synchronization
import Testing
@testable import AppState

/// Answers with one bullet and keeps the prompts it was given.
final class RecordingModel: TextModel {
    let contextSize = 8_192
    let name = "Fake model"
    private let prompts = Mutex<[String]>([])

    var received: [String] {
        prompts.withLock { $0 }
    }

    func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String {
        prompts.withLock { $0.append(prompt) }
        return "- Renames the greeting.\n"
    }
}

@MainActor
@Suite struct SummaryStoreTests {
    @Test func aPullRequestIsExplainedFromItsDescriptionAndDiff() async throws {
        let transport = FakeHTTPTransport { request in
            if request.url?.path.hasSuffix("/pulls/1/files") == true {
                return HTTPURLResponse.reply(200, #"[{"filename":"README.md","status":"modified","additions":1,"deletions":1,"patch":"@@ -1 +1 @@\n-Hello\n+Hi there"}]"#, to: request)
            }
            let detail = PullRequestStoreTests.detail.replacingOccurrences(of: #""bodyHTML":"""#, with: #""bodyHTML":"","bodyText":"Shorter greeting.""#)
            return HTTPURLResponse.reply(200, detail, to: request)
        }
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let model = RecordingModel()
        let store = PullRequestStore(summary: pullRequest("PR_1"), client: client) { model }

        await store.explanation.explain()

        #expect(store.explanation.state == .done("- Renames the greeting.", by: "Fake model"))
        let prompt = try #require(model.received.first)
        #expect(prompt.contains("Description:\nShorter greeting."))
        #expect(prompt.contains("File: README.md\n@@ -1,1 +1,1 @@\n-Hello\n+Hi there\n"))
    }

    /// M7 step 4: Explain reads the uncommitted changes with each file's place, so a partly staged file isn't read as
    /// one diff, and an untracked file's lines come from the file.
    @Test func uncommittedChangesAreExplainedWithWhereEachFileIs() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "agui-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("draft\n".utf8).write(to: folder.appending(path: "new.txt"))
        let runner = FakeCommandRunner { command in
            let arguments = command.arguments
            let line = arguments.contains("--cached") ? "+two" : "+three"
            if arguments.contains("--name-status") {
                return .exited(0, stdout: "M\0a.txt\0")
            }
            if arguments.contains("--numstat") {
                return .exited(0, stdout: "1\t0\ta.txt\0")
            }
            return .exited(0, stdout: "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1,2 @@\n one\n\(line)\n")
        }
        let model = RecordingModel()
        let store = WorkingChangesStore(repository: Repository(path: folder.path), branch: "main", git: Git(runner: runner)) { model }
        await store.load(WorkingStatus(staged: 1, unstaged: 1, untracked: 1, paths: ["a.txt", "new.txt"], untrackedPaths: ["new.txt"], unstagedPaths: ["a.txt"]))

        await store.explanation.explain()

        #expect(store.explanation.state == .done("- Renames the greeting.", by: "Fake model"))
        // Each place of a file is its own request, so a partly staged file isn't read as one diff.
        let received = model.received
        #expect(received.count == 4)
        #expect(received.contains("File: a.txt (staged)\n@@ -1,1 +1,2 @@\n one\n+two\n"))
        #expect(received.contains("File: a.txt (not staged)\n@@ -1,1 +1,2 @@\n one\n+three\n"))
        #expect(received.contains("File: new.txt (new, untracked)\n@@ -0,0 +1,1 @@\n+draft\n"))
        #expect(try #require(received.last).hasPrefix("Title: Uncommitted changes on main\n"))
    }

    /// M9 step 6: a pull request's files are read in review order, a lockfile and a deleted file get a note instead of a
    /// request, and each file's sentence is kept by its path for the file list.
    @Test func aPullRequestIsReadFileByFileInReviewOrderWithNotesForWhatNeedntBeRead() async throws {
        let files = """
        [{"filename":"package-lock.json","status":"modified","additions":2,"deletions":0,"patch":"@@ -1 +1,3 @@\\n a\\n+b\\n+c"},
         {"filename":"Tests/SmallTests.swift","status":"modified","additions":1,"deletions":0,"patch":"@@ -1 +1,2 @@\\n a\\n+test"},
         {"filename":"Sources/Small.swift","status":"modified","additions":1,"deletions":0,"patch":"@@ -1 +1,2 @@\\n a\\n+small"},
         {"filename":"Old.swift","status":"removed","additions":0,"deletions":1,"patch":"@@ -1 +0,0 @@\\n-gone"},
         {"filename":"Sources/Big.swift","status":"modified","additions":3,"deletions":0,"patch":"@@ -1 +1,4 @@\\n a\\n+one\\n+two\\n+three"}]
        """
        let transport = FakeHTTPTransport { request in
            if request.url?.path.hasSuffix("/pulls/1/files") == true {
                return HTTPURLResponse.reply(200, files, to: request)
            }
            return HTTPURLResponse.reply(200, PullRequestStoreTests.detail, to: request)
        }
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let model = RecordingModel()
        let store = PullRequestStore(summary: pullRequest("PR_1"), client: client) { model }

        await store.explanation.explain()

        let received = model.received
        // A request for each of the three files worth reading, and the summary.
        #expect(received.count == 4)
        #expect(Set(received.prefix(3).compactMap { $0.split(separator: "\n").first.map(String.init) }) == ["File: Sources/Big.swift", "File: Sources/Small.swift", "File: Tests/SmallTests.swift"])
        let summaryPrompt = try #require(received.last)
        let rows = summaryPrompt.split(separator: "\n").filter { $0.hasPrefix("- ") }.compactMap { $0.dropFirst(2).split(separator: ":").first.map(String.init) }
        // In review order within each group: code, then tests (the lockfile is a code path, so it's with the code).
        #expect(rows == ["Sources/Big.swift", "Old.swift", "Sources/Small.swift", "package-lock.json", "Tests/SmallTests.swift"])
        let sentences = store.explanation.fileSentences
        #expect(sentences["Old.swift"] == "Deleted file.")
        #expect(sentences["package-lock.json"] == "Dependency lockfile.")
        #expect(sentences["Sources/Big.swift"] == "Renames the greeting.")
        #expect(sentences.count == 5)
    }

    @Test func aSecondRunAsksNothingAgainUntilItIsAskedFresh() async throws {
        let model = RecordingModel()
        let files = ["A.swift", "B.swift"].map { Change.File(path: $0, hunks: UnifiedDiff.parse("@@ -1 +1 @@\n-old\n+new \($0)\n")) }
        let store = SummaryStore(makeModel: { model }) {
            Change(kind: .pullRequest, title: "t", description: "", files: files)
        }

        await store.explain()
        #expect(model.received.count == 3)
        await store.explain()
        #expect(model.received.count == 3)

        store.startFresh()
        for _ in 0..<100 where model.received.count < 6 || store.isWorking {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.received.count == 6)
    }

    /// Answers the first request at once and holds every other, so a run can be stopped with one sentence in.
    final class HoldingModel: TextModel {
        let contextSize = 8_192
        let name = "Holding"
        private let count = Mutex(0)

        func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String {
            let number = count.withLock { value in
                value += 1
                return value
            }
            if number > 1 {
                try await Task.sleep(for: .seconds(30))
            }
            return "Does a thing."
        }
    }

    @Test func stoppingARunDropsTheSentencesAlreadyShown() async throws {
        let files = ["A.swift", "B.swift"].map { Change.File(path: $0, hunks: UnifiedDiff.parse("@@ -1 +1 @@\n-old\n+new\n")) }
        let store = SummaryStore(makeModel: { HoldingModel() }) {
            Change(kind: .pullRequest, title: "t", description: "", files: files)
        }
        store.start()
        for _ in 0..<100 where store.fileSentences.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(store.fileSentences.count == 1)

        store.cancel()
        for _ in 0..<100 where store.state != .idle {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(store.state == .idle)
        #expect(store.fileSentences.isEmpty)
    }

    @Test func aFailedRunDropsTheSentencesAlreadyShown() async throws {
        struct Failing: TextModel {
            let contextSize = 8_192
            let name = "Failing"
            func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String {
                if prompt.hasPrefix("File: ") {
                    return "Does a thing."
                }
                throw SummaryError.unavailable("No summary today.")
            }
        }
        let files = ["A.swift", "B.swift"].map { Change.File(path: $0, hunks: UnifiedDiff.parse("@@ -1 +1 @@\n-old\n+new\n")) }
        let store = SummaryStore(makeModel: { Failing() }) {
            Change(kind: .pullRequest, title: "t", description: "", files: files)
        }

        await store.explain()

        #expect(store.state == .failed("No summary today."))
        #expect(store.fileSentences.isEmpty)
    }

    @Test func resettingDropsTheFileSentences() async {
        let files = ["A.swift", "B.swift"].map { Change.File(path: $0, hunks: UnifiedDiff.parse("@@ -1 +1 @@\n-old\n+new\n")) }
        let store = SummaryStore(makeModel: { RecordingModel() }) {
            Change(kind: .pullRequest, title: "t", description: "", files: files)
        }
        await store.explain()
        #expect(store.fileSentences.count == 2)
        store.reset()
        #expect(store.fileSentences.isEmpty)
    }

    @Test func whenTheModelIsUnavailableTheStoreSaysWhy() async {
        let reason = "Turn on Apple Intelligence in System Settings ▸ Apple Intelligence & Siri to write summaries."
        let store = SummaryStore(makeModel: { throw SummaryError.unavailable(reason) }) {
            Change(kind: .commit, title: "t", description: "", files: [])
        }
        await store.explain()
        #expect(store.state == .failed(reason))
    }

    @Test func cancellingStopsTheSummary() async throws {
        let store = SummaryStore(makeModel: { RecordingModel() }) {
            try await Task.sleep(for: .seconds(30))
            return Change(kind: .commit, title: "t", description: "", files: [])
        }
        store.start()
        try await Task.sleep(for: .milliseconds(50))
        #expect(store.isWorking)
        store.cancel()
        try await Task.sleep(for: .milliseconds(50))
        #expect(store.state == .idle)
    }
}

/// Opt-in: `AGUI_LIVE=1 swift test --package-path Packages/AnotherGitUIKit --filter SummaryLiveTests`.
/// A real pull request of this repository (`AGUI_SUMMARY_PR`, default #24; `AGUI_SUMMARY_REPO` picks another one, read-only), read from GitHub with gh's token
/// for quangdvn and explained by Apple Intelligence on this Mac. Prints the summary and timings, never the token.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE"] == "1"))
struct SummaryLiveTests {
    @Test func appleIntelligenceExplainsARealPullRequest() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let tokens = TokenProvider(cli: GhCLI(path: gh.path, runner: runner))
        let account = AccountID(host: "github.com", login: "quangdvn")
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in try await tokens.token(for: account) }
        let number = Int(ProcessInfo.processInfo.environment["AGUI_SUMMARY_PR"] ?? "") ?? 24
        let store = PullRequestStore(summary: try await client.pullRequestSummary(repository: ProcessInfo.processInfo.environment["AGUI_SUMMARY_REPO"] ?? "quangdvn/another-git-ui", number: number), client: client)
        let started = ContinuousClock.now

        await store.explanation.explain()

        guard case .done(let summary, let author) = store.explanation.state else {
            Issue.record("expected a summary, got \(store.explanation.state)")
            return
        }
        let sentences = (store.files ?? []).map { "- \($0.path): \(store.explanation.fileSentences[$0.path] ?? "(none)")" }.joined(separator: "\n")
        print("SUMMARY #\(number) files=\(store.files?.count ?? 0) by \(author) in \(ContinuousClock.now - started):\n\(summary)\nFILES\n\(sentences)")
        #expect(summary.contains("- "))
    }
}
