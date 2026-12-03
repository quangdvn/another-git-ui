import AppKit
import Foundation
import GitHubAPI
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

    func store() -> WorkflowRunStore {
        let transport = FakeHTTPTransport { request in
            switch request.url?.path ?? "" {
            case "/repos/o/r/actions/runs/7": HTTPURLResponse.reply(200, Self.run, to: request)
            case "/repos/o/r/actions/runs/7/jobs": HTTPURLResponse.reply(200, Self.jobs, to: request)
            case "/repos/o/r/contents/.github/workflows/pipeline.yml":
                HTTPURLResponse.reply(200, #"{"encoding":"base64","content":"\#(Data(Self.yaml.utf8).base64EncodedString())"}"#, to: request)
            case "/repos/o/r/actions/jobs/4/logs": HTTPURLResponse.reply(302, headers: ["Location": "https://results.example.com/log"], to: request)
            case "/log": HTTPURLResponse.reply(200, Self.log, to: request)
            default: HTTPURLResponse.reply(404, #"{"message":"Not Found"}"#, to: request)
            }
        }
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        return WorkflowRunStore(repository: "o/r", runID: 7, selecting: 4, client: client)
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

    @Test func theSubtitleSaysWhatAndHowLong() async throws {
        let store = store()
        await store.refresh()
        let run = try #require(store.run)
        let subtitle = WorkflowRunView.subtitle(run, jobs: store.jobs, now: Date(timeIntervalSince1970: 1_800_000_000 + 300))
        #expect(subtitle.hasPrefix("Add the run graph · pull request · feat/actions-runs · "))
    }
}
