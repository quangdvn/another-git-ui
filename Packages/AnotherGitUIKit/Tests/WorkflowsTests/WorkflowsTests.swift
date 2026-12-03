import Foundation
import GitHubAPI
import Testing
@testable import Workflows

@Suite struct WorkflowFileTests {
    static let pipeline = """
    name: Pipeline
    on: push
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
        needs:
          - lint
      "deploy":
        needs: [test, docs]
        uses: ./.github/workflows/deploy.yml
      report:
        name: "Report ${{ github.ref }}"
        needs: deploy
    """

    @Test func readsThisRepositorysCI() throws {
        let ci = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../.github/workflows/ci.yml"), encoding: .utf8)
        let file = try #require(WorkflowFile.parse(ci))
        #expect(file.name == "CI")
        #expect(file.jobs == [WorkflowFile.Job(id: "build-and-test")])
    }

    @Test func readsNeedsInEveryFormAndMatricesAndCalls() throws {
        let file = try #require(WorkflowFile.parse(Self.pipeline))
        #expect(file.name == "Pipeline")
        #expect(file.jobs.map(\.id) == ["lint", "build", "test", "docs", "deploy", "report"])
        #expect(file.jobs.map(\.needs) == [[], ["lint"], ["build"], ["lint"], ["test", "docs"], ["deploy"]])
        #expect(file.jobs.map(\.title) == ["lint", "Build", "test", "docs", "deploy", "Report ${{ github.ref }}"])
        #expect(file.jobs[2].hasMatrix && !file.jobs[1].hasMatrix)
        #expect(file.jobs[4].uses == "./.github/workflows/deploy.yml")
    }

    @Test(arguments: ["jobs: [unclosed", "just text", "name: no jobs here\non: push\n", ""])
    func somethingElseIsNoWorkflow(_ text: String) {
        #expect(WorkflowFile.parse(text) == nil)
    }
}

@Suite struct RunGraphTests {
    static func job(_ id: Int, _ name: String, _ status: WorkflowJob.Status = .completed, _ conclusion: String? = "success") -> WorkflowJob {
        WorkflowJob(id: id, name: name, status: status, conclusion: status == .completed ? conclusion : nil)
    }

    @Test func layOutColumnsByNeedsAndGroupMatricesAndCalls() throws {
        let file = try #require(WorkflowFile.parse(WorkflowFileTests.pipeline))
        let jobs = [
            Self.job(1, "lint"), Self.job(2, "Build"),
            Self.job(3, "test (ubuntu)"), Self.job(4, "test (macos)", .completed, "failure"),
            Self.job(5, "docs", .inProgress), Self.job(6, "deploy / release", .queued),
            Self.job(7, "Post-run cleanup"),
        ]
        let graph = RunGraph.make(file: file, jobs: jobs)
        #expect(graph.hasEdges)
        #expect(graph.columns.map { $0.map(\.id) } == [["lint", "api:7"], ["build", "docs"], ["test"], ["deploy"], ["report"]])
        let nodes = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
        #expect(nodes["test"]?.jobs.map(\.id) == [3, 4] && nodes["test"]?.isGroup == true)
        #expect(nodes["test"]?.state == .failed)
        #expect(nodes["docs"]?.state == .running)
        #expect(nodes["deploy"]?.isGroup == true && nodes["deploy"]?.state == .queued)
        #expect(nodes["report"]?.jobs.isEmpty == true && nodes["report"]?.state == .pending)
        #expect(nodes["deploy"]?.needs == ["test", "docs"])
    }

    @Test func aNameWithAnExpressionMatchesItsJobs() {
        let file = WorkflowFile(jobs: [WorkflowFile.Job(id: "build", name: "Build ${{ matrix.os }}", hasMatrix: true), WorkflowFile.Job(id: "build-docs")])
        #expect(RunGraph.owner(of: "Build ubuntu-latest", among: file.jobs) == "build")
        #expect(RunGraph.owner(of: "build-docs (x)", among: file.jobs) == "build-docs")
        #expect(RunGraph.owner(of: "Unrelated", among: file.jobs) == nil)
        // An expression that comes out empty, as in vercel/next.js's build_and_test.yml.
        let deployed = WorkflowFile.Job(id: "test-deploy", name: "Test when deployed (${{ matrix.cache && 'cache, ' || '' }}${{ matrix.builder }}, ${{ matrix.group }})")
        #expect(RunGraph.owner(of: "Test when deployed (turbopack, 1/2)", among: [deployed]) == "test-deploy")
        #expect(RunGraph.owner(of: "Test when deployed (cache, webpack, 2/2)", among: [deployed]) == "test-deploy")
        #expect(RunGraph.owner(of: "Test when deployed (cache, webpack, 2/2) / build", among: [deployed]) == "test-deploy")
    }

    @Test func withoutTheFileTheJobsAreAList() {
        let graph = RunGraph.make(file: nil, jobs: [Self.job(1, "a"), Self.job(2, "b", .inProgress)])
        #expect(!graph.hasEdges)
        #expect(graph.columns.map { $0.map(\.title) } == [["a", "b"]])
        #expect(graph.nodes.map(\.state) == [.succeeded, .running])
    }
}

@Suite struct JobLogTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func stamp(_ seconds: Int, _ fraction: String = "1234567") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(from: start.addingTimeInterval(TimeInterval(seconds))) + ".\(fraction)Z"
    }

    @Test func eachLineGoesToTheStepRunningThen() {
        let steps = [
            WorkflowJob.Step(number: 1, name: "Set up job", status: .completed, conclusion: "success", startedAt: Self.start, completedAt: Self.start + 4),
            WorkflowJob.Step(number: 2, name: "Run actions/checkout", status: .completed, conclusion: "success", startedAt: Self.start + 4, completedAt: Self.start + 9),
            WorkflowJob.Step(number: 3, name: "Test the package", status: .completed, conclusion: "failure", startedAt: Self.start + 9, completedAt: Self.start + 20),
            WorkflowJob.Step(number: 4, name: "Build the app", status: .completed, conclusion: "skipped"),
        ]
        let text = "\u{FEFF}" + [
            "\(Self.stamp(0)) Current runner version: '2.338.2'",
            "\(Self.stamp(2)) ##[group]Runner Image",
            "\(Self.stamp(2, "5")) Image: macos-27",
            "\(Self.stamp(3)) ##[endgroup]",
            "\(Self.stamp(4)) ##[group]Run actions/checkout@v7",
            "\(Self.stamp(8))",
            "\(Self.stamp(9)) swift test --package-path Packages/AnotherGitUIKit",
            "\(Self.stamp(19)) ##[error]Process completed with exit code 1.",
        ].joined(separator: "\n") + "\n"
        let log = JobLog.cut(text, jobID: 7, steps: steps)
        #expect(log.sections.map(\.step) == [1, 2, 3])
        #expect(log.sections[0].lines == ["Current runner version: '2.338.2'", "▸ Runner Image", "Image: macos-27"])
        #expect(log.sections[1].lines == ["▸ Run actions/checkout@v7", ""])
        #expect(log.sections[2].lines == ["swift test --package-path Packages/AnotherGitUIKit", "Error: Process completed with exit code 1."])
        #expect(log.firstToShow?.step == 3)
    }

    @Test func withoutStepTimesTheLogIsOneSection() {
        let log = JobLog.cut("\(Self.stamp(0)) hello\n\(Self.stamp(1)) world\n", jobID: 1, steps: [])
        #expect(log.sections.map(\.lines) == [["hello", "world"]])
    }
}
