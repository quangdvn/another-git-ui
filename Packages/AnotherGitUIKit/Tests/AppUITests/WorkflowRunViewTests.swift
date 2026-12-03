import AppKit
import Foundation
import GHAuth
import GitHubAPI
import Shell
import SwiftUI
import Testing
@testable import AppState
@testable import AppUI

@MainActor
@Suite struct WorkflowRunViewTests {
    nonisolated static let yaml = """
    name: Pipeline
    jobs:
      lint:
        runs-on: ubuntu-latest
      build:
        name: Build
        needs: lint
      test:
        needs: [build]
        strategy:
          matrix:
            os: [ubuntu, macos]
      docs:
        needs: lint
      deploy:
        needs: [test, docs]
        uses: ./.github/workflows/deploy.yml
      report:
        needs: deploy
    """
    nonisolated static let run = #"{"id":7,"name":"Pipeline","display_title":"Add the run graph","run_number":42,"run_attempt":2,"event":"pull_request","status":"in_progress","conclusion":null,"head_branch":"feat/actions-runs","head_sha":"abc123","path":".github/workflows/pipeline.yml","html_url":"https://github.com/o/r/actions/runs/7","run_started_at":"2027-01-15T08:00:00Z"}"#
    nonisolated static func job(_ id: Int, _ name: String, _ status: String, _ conclusion: String?, from: Int, to: Int?, steps: String = "[]") -> String {
        func time(_ s: Int) -> String { String(format: "\"2027-01-15T08:%02d:%02dZ\"", s / 60, s % 60) }
        return #"{"id":\#(id),"name":"\#(name)","status":"\#(status)","conclusion":\#(conclusion.map { "\"\($0)\"" } ?? "null"),"started_at":\#(time(from)),"completed_at":\#(to.map(time) ?? "null"),"steps":\#(steps)}"#
    }
    nonisolated static let failedSteps = #"[{"number":1,"name":"Set up job","status":"completed","conclusion":"success","started_at":"2027-01-15T08:01:00Z","completed_at":"2027-01-15T08:01:05Z"},{"number":2,"name":"Run the tests","status":"completed","conclusion":"failure","started_at":"2027-01-15T08:01:05Z","completed_at":"2027-01-15T08:03:20Z"},{"number":3,"name":"Upload results","status":"completed","conclusion":"skipped"}]"#
    nonisolated static let jobs = #"{"total_count":6,"jobs":["# + [
        job(1, "lint", "completed", "success", from: 0, to: 42),
        job(2, "Build", "completed", "success", from: 45, to: 160),
        job(3, "test (ubuntu)", "in_progress", nil, from: 165, to: nil),
        job(4, "test (macos)", "completed", "failure", from: 60, to: 200, steps: failedSteps),
        job(5, "docs", "completed", "success", from: 45, to: 80),
        job(6, "deploy / release", "queued", nil, from: 0, to: nil),
    ].joined(separator: ",") + "]}"
    nonisolated static let log = "2027-01-15T08:01:01.0Z Setting up the runner\n2027-01-15T08:01:06.0Z ##[group]Run swift test\n2027-01-15T08:02:10.0Z Test Suite 'All tests' started\n2027-01-15T08:03:19.0Z ##[error]Process completed with exit code 1.\n"

    /// The same run once it has failed: the other test job passed, and what needed it was skipped.
    nonisolated static let failedRun = run.replacingOccurrences(of: #""status":"in_progress","conclusion":null"#, with: #""status":"completed","conclusion":"failure""#)
    nonisolated static let failedJobs = #"{"total_count":7,"jobs":["# + [
        job(1, "lint", "completed", "success", from: 0, to: 42),
        job(2, "Build", "completed", "success", from: 45, to: 160),
        job(3, "test (ubuntu)", "completed", "success", from: 165, to: 290),
        job(4, "test (macos)", "completed", "failure", from: 60, to: 200, steps: failedSteps),
        job(5, "docs", "completed", "success", from: 45, to: 80),
        job(6, "deploy / release", "completed", "skipped", from: 290, to: 290),
        job(7, "report", "completed", "skipped", from: 290, to: 290),
    ].joined(separator: ",") + "]}"

    func store(run: String = Self.run, jobs: String = Self.jobs, selecting: Int? = 4) -> WorkflowRunStore {
        let transport = FakeHTTPTransport { request in
            switch request.url?.path ?? "" {
            case "/repos/o/r/actions/runs/7": HTTPURLResponse.reply(200, run, to: request)
            case "/repos/o/r/actions/runs/7/jobs": HTTPURLResponse.reply(200, jobs, to: request)
            case "/repos/o/r/contents/.github/workflows/pipeline.yml":
                HTTPURLResponse.reply(200, #"{"encoding":"base64","content":"\#(Data(Self.yaml.utf8).base64EncodedString())"}"#, to: request)
            case "/repos/o/r/actions/jobs/4/logs": HTTPURLResponse.reply(302, headers: ["Location": "https://results.example.com/log"], to: request)
            case "/log": HTTPURLResponse.reply(200, Self.log, to: request)
            default: HTTPURLResponse.reply(404, #"{"message":"Not Found"}"#, to: request)
            }
        }
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        return WorkflowRunStore(repository: "o/r", runID: 7, selecting: selecting, client: client)
    }

    @Test func aRunningPipelineRendersInLightAndDark() async throws {
        let store = store()
        await store.refresh()
        #expect(store.graph?.columns.count == 5)
        #expect(store.log?.firstToShow?.name == "Run the tests")
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = WorkflowRunView(store: store) {}
                .frame(width: 1240, height: 720)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 1240, appearance: appearance, name: "workflow-run-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func aFailedRunOpensAtItsFailedJob() async throws {
        let store = store(run: Self.failedRun, jobs: Self.failedJobs, selecting: nil)
        await store.refresh()
        #expect(store.selectedJobID == 4)
        #expect(store.log?.firstToShow?.name == "Run the tests")
        let view = WorkflowRunView(store: store) {}
            .frame(width: 1240, height: 720)
            .environment(\.colorScheme, .light)
        let url = try Snapshot.writeHosted(view, width: 1240, appearance: .aqua, name: "workflow-run-failed")
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func theSubtitleSaysWhatAndHowLong() async throws {
        let store = store()
        await store.refresh()
        let run = try #require(store.run)
        let subtitle = WorkflowRunView.subtitle(run, jobs: store.jobs, now: Date(timeIntervalSince1970: 1_800_000_000 + 300))
        #expect(subtitle.hasPrefix("Add the run graph · pull request · feat/actions-runs · "))
    }
}

/// Opt-in, read-only: `AGUI_LIVE=1 swift test --package-path Packages/AnotherGitUIKit --filter WorkflowRunViewLiveTests`.
/// Renders vercel/next.js's finished 109-job run 47041554025 as the sheet shows it.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE"] == "1"))
struct WorkflowRunViewLiveTests {
    @Test func aBigPublicRunRenders() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let tokens = TokenProvider(cli: GhCLI(path: gh.path, runner: runner))
        let account = AccountID(host: "github.com", login: "quangdvn")
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in try await tokens.token(for: account) }
        let store = WorkflowRunStore(repository: "vercel/next.js", runID: 47041554025, client: client)
        await store.refresh()
        let graph = try #require(store.graph)
        let view = WorkflowRunView(store: store) {}.frame(width: 1240, height: 720)
        let url = try Snapshot.writeHosted(view, width: 1240, appearance: .darkAqua, name: "workflow-run-next-js")
        print("live: next.js jobs=\(store.jobs.count) nodes=\(graph.nodes.count) columns=\(graph.columns.count) selected=\(store.selectedJob?.name ?? "-") step=\(store.log?.firstToShow?.name ?? "-") png=\(url.lastPathComponent)")
        #expect(store.jobs.count == 109 && store.log != nil)
    }
}
