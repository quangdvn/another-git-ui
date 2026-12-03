import Foundation
import GHAuth
import GitHubAPI
import Shell
import Synchronization
import Testing
import Workflows
@testable import AppState

@MainActor
@Suite struct WorkflowRunStoreTests {
    nonisolated static let yaml = "name: CI\njobs:\n  lint:\n    runs-on: ubuntu-latest\n  test:\n    needs: lint\n"
    nonisolated static func run(_ status: String, _ conclusion: String?) -> String {
        #"{"id":7,"name":"CI","display_title":"t","run_number":3,"run_attempt":1,"event":"pull_request","status":"\#(status)","conclusion":\#(conclusion.map { "\"\($0)\"" } ?? "null"),"head_branch":"f","head_sha":"abc123","path":".github/workflows/ci.yml","html_url":"https://github.com/o/r/actions/runs/7"}"#
    }
    nonisolated static let jobs = #"{"total_count":2,"jobs":[{"id":11,"name":"lint","status":"completed","conclusion":"success","steps":[]},{"id":12,"name":"test","status":"completed","conclusion":"failure","started_at":"2027-01-15T08:00:00Z","steps":[{"number":1,"name":"Set up job","status":"completed","conclusion":"success","started_at":"2027-01-15T08:00:00Z","completed_at":"2027-01-15T08:00:04Z"},{"number":2,"name":"Test","status":"completed","conclusion":"failure","started_at":"2027-01-15T08:00:04Z","completed_at":"2027-01-15T08:00:09Z"}]}]}"#

    final class Counter: Sendable {
        private let paths = Mutex<[String]>([])
        func record(_ path: String) { paths.withLock { $0.append(path) } }
        func count(_ path: String) -> Int { paths.withLock { $0.filter { $0 == path }.count } }
    }

    /// Answers the run (with `runs` in turn), its jobs, the file (or 404), and a job log through its redirect.
    func store(runs: [String], fileFound: Bool = true, counter: Counter = Counter(), sleeps: Counter = Counter()) -> WorkflowRunStore {
        let remaining = Mutex(runs)
        let transport = FakeHTTPTransport { request in
            let path = request.url?.path ?? ""
            counter.record(path)
            switch path {
            case "/repos/o/r/actions/runs/7":
                let body = remaining.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
                return HTTPURLResponse.reply(200, body, to: request)
            case "/repos/o/r/actions/runs/7/jobs":
                return HTTPURLResponse.reply(200, Self.jobs, to: request)
            case "/repos/o/r/contents/.github/workflows/ci.yml":
                return fileFound
                    ? HTTPURLResponse.reply(200, #"{"encoding":"base64","content":"\#(Data(Self.yaml.utf8).base64EncodedString())"}"#, to: request)
                    : HTTPURLResponse.reply(404, #"{"message":"Not Found"}"#, to: request)
            case "/repos/o/r/actions/jobs/12/logs":
                return HTTPURLResponse.reply(302, headers: ["Location": "https://results.example.com/log"], to: request)
            case "/log":
                return HTTPURLResponse.reply(200, "2027-01-15T08:00:01.0Z setting up\n2027-01-15T08:00:05.0Z ##[error]boom\n", to: request)
            default:
                return HTTPURLResponse.reply(404, #"{"message":"Not Found"}"#, to: request)
            }
        }
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        return WorkflowRunStore(repository: "o/r", runID: 7, client: client, sleep: { _ in sleeps.record("sleep") })
    }

    @Test func aFinishedRunShowsItsGraphAndTheFailedJobsLog() async {
        let store = store(runs: [Self.run("completed", "failure")])
        await store.follow()
        #expect(store.graph?.columns.map { $0.map(\.id) } == [["lint"], ["test"]])
        #expect(store.selectedJobID == 12)
        #expect(store.log?.sections.map(\.lines) == [["setting up"], ["Error: boom"]])
        #expect(store.log?.firstToShow?.name == "Test")
    }

    @Test func aRunningRunIsFollowedUntilItEnds() async {
        let counter = Counter()
        let sleeps = Counter()
        let store = store(runs: [Self.run("in_progress", nil), Self.run("in_progress", nil), Self.run("completed", "success")], counter: counter, sleeps: sleeps)
        await store.follow()
        #expect(store.run?.isFinished == true)
        #expect(sleeps.count("sleep") == 2)
        #expect(counter.count("/repos/o/r/actions/runs/7") == 3)
        // The file at the run's commit is read once.
        #expect(counter.count("/repos/o/r/contents/.github/workflows/ci.yml") == 1)
    }

    @Test func withoutTheFileTheJobsAreAList() async {
        let store = store(runs: [Self.run("completed", "success")], fileFound: false)
        await store.follow()
        #expect(store.graph?.hasEdges == false)
        #expect(store.graph?.nodes.map(\.title) == ["lint", "test"])
    }
}

/// Opt-in, read-only: `AGUI_LIVE=1 swift test --package-path Packages/AnotherGitUIKit --filter WorkflowRunLiveTests`.
/// vercel/next.js's `build_and_test.yml` run 47041554025 (finished, 109 jobs, three called workflows), through the
/// store as the app runs it. Prints counts and timings only.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE"] == "1"))
struct WorkflowRunLiveTests {
    @Test func aBigPublicRunBecomesAGraph() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let tokens = TokenProvider(cli: GhCLI(path: gh.path, runner: runner))
        let account = AccountID(host: "github.com", login: "quangdvn")
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in try await tokens.token(for: account) }
        let store = WorkflowRunStore(repository: "vercel/next.js", runID: 47041554025, client: client)
        let started = ContinuousClock.now
        await store.follow()
        let graph = try #require(store.graph)
        let groups = graph.nodes.filter(\.isGroup).count
        let unmatched = graph.nodes.filter { $0.id.hasPrefix("api:") }.count
        print("live: next.js run jobs=\(store.jobs.count) nodes=\(graph.nodes.count) columns=\(graph.columns.count) groups=\(groups) unmatched=\(unmatched) edges=\(graph.hasEdges) selected=\(store.selectedJob?.name ?? "-") logSections=\(store.log?.sections.count ?? 0) in \(ContinuousClock.now - started)")
        let unmatchedNames = graph.nodes.filter { $0.id.hasPrefix("api:") }.map(\.title)
        if !unmatchedNames.isEmpty {
            print("live: unmatched \(unmatchedNames)")
        }
        #expect(store.jobs.count == 109)
        #expect(unmatchedNames.isEmpty)
        #expect(graph.hasEdges && graph.columns.count > 1)
        #expect(store.log != nil)
    }
}
