import Foundation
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
        let prompt = try #require(model.received.first)
        #expect(prompt.hasPrefix("Title: Uncommitted changes on main\n"))
        #expect(prompt.contains("File: a.txt (staged)\n@@ -1,1 +1,2 @@\n one\n+two\n"))
        #expect(prompt.contains("File: a.txt (not staged)\n@@ -1,1 +1,2 @@\n one\n+three\n"))
        #expect(prompt.contains("File: new.txt (new, untracked)\n@@ -0,0 +1,1 @@\n+draft\n"))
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
/// A real pull request of this repository (`AGUI_SUMMARY_PR`, default #24), read from GitHub with gh's token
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
        let store = PullRequestStore(summary: try await client.pullRequestSummary(repository: "quangdvn/another-git-ui", number: number), client: client)
        let started = ContinuousClock.now

        await store.explanation.explain()

        guard case .done(let summary, let author) = store.explanation.state else {
            Issue.record("expected a summary, got \(store.explanation.state)")
            return
        }
        print("SUMMARY #\(number) files=\(store.files?.count ?? 0) by \(author) in \(ContinuousClock.now - started):\n\(summary)")
        #expect(summary.contains("- "))
    }
}
