import Foundation
import Testing
@testable import GitHubAPI

@Suite struct WorkflowRunTests {
    func client(_ transport: FakeHTTPTransport) -> GitHubClient {
        GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
    }

    /// The shape of `GET …/actions/runs/{id}` (checked live on 2026-12-03), with fake values.
    @Test func readsARun() async throws {
        let body = #"""
        {"id":47045191370,"name":"CI","display_title":"fix: merge through merge-async","run_number":150,"run_attempt":1,
         "event":"pull_request","status":"in_progress","conclusion":null,"head_branch":"fix/merge-async",
         "head_sha":"4b537be0a1","path":".github/workflows/ci.yml","html_url":"https://github.com/octo-org/app/actions/runs/47045191370",
         "run_started_at":"2026-12-03T05:48:05Z","updated_at":"2026-12-03T05:50:00Z"}
        """#
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(200, body, to: $0) }
        let run = try await client(transport).workflowRun(repository: "octo-org/app", id: 47045191370)
        #expect(run.name == "CI" && run.number == 150 && run.attempt == 1 && run.event == "pull_request")
        #expect(run.status == .inProgress && !run.isFinished && run.path == ".github/workflows/ci.yml")
        #expect(transport.requests.first?.url?.path == "/repos/octo-org/app/actions/runs/47045191370")
    }

    @Test func readsEveryJobAcrossPages() async throws {
        @Sendable func jobs(_ range: Range<Int>) -> String {
            range.map { #"{"id":\#($0),"name":"job \#($0)","status":"completed","conclusion":"success","steps":[]}"# }.joined(separator: ",")
        }
        let transport = FakeHTTPTransport { request in
            let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value
            let body = page == "1" ? #"{"total_count":109,"jobs":["# + jobs(0..<100) + "]}" : #"{"total_count":109,"jobs":["# + jobs(100..<109) + "]}"
            return HTTPURLResponse.reply(200, body, to: request)
        }
        let all = try await client(transport).workflowJobs(repository: "octo-org/app", runID: 7)
        #expect(all.count == 109 && all.last?.name == "job 108")
        #expect(transport.requests.count == 2)
    }

    /// Following a running workflow: each page sends its own ETag again, and a 304 gives back the jobs read before.
    @Test func anUnchangedJobListIsA304PerPage() async throws {
        @Sendable func jobs(_ range: Range<Int>) -> String {
            range.map { #"{"id":\#($0),"name":"job \#($0)","status":"in_progress","steps":[]}"# }.joined(separator: ",")
        }
        let transport = FakeHTTPTransport { request in
            let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value ?? ""
            let etag = #"W/"page-\#(page)""#
            if request.value(forHTTPHeaderField: "If-None-Match") == etag {
                return HTTPURLResponse.reply(304, headers: ["ETag": etag], to: request)
            }
            let body = page == "1" ? #"{"total_count":109,"jobs":["# + jobs(0..<100) + "]}" : #"{"total_count":109,"jobs":["# + jobs(100..<109) + "]}"
            return HTTPURLResponse.reply(200, body, headers: ["ETag": etag], to: request)
        }
        let github = client(transport)
        let first = try await github.workflowJobs(repository: "octo-org/app", runID: 7)
        let again = try await github.workflowJobs(repository: "octo-org/app", runID: 7)
        #expect(first.count == 109 && again == first)
        #expect(transport.requests.map { $0.value(forHTTPHeaderField: "If-None-Match") } == [nil, nil, #"W/"page-1""#, #"W/"page-2""#])
    }

    @Test func readsTheWorkflowFileAtTheRunsCommit() async throws {
        let yaml = "name: CI\njobs:\n  build:\n    runs-on: ubuntu-latest\n"
        let encoded = Data(yaml.utf8).base64EncodedString().enumerated().map { $0.offset % 60 == 59 ? "\($0.element)\\n" : String($0.element) }.joined()
        let transport = FakeHTTPTransport { request in
            request.url?.path == "/repos/octo-org/app/contents/.github/workflows/ci.yml"
                ? HTTPURLResponse.reply(200, #"{"encoding":"base64","content":"\#(encoded)"}"#, to: request)
                : HTTPURLResponse.reply(404, #"{"message":"Not Found"}"#, to: request)
        }
        let github = client(transport)
        #expect(try await github.workflowFile(repository: "octo-org/app", path: ".github/workflows/ci.yml", ref: "4b537be0a1") == yaml)
        #expect(transport.requests.first?.url?.query == "ref=4b537be0a1")
        #expect(try await github.workflowFile(repository: "octo-org/app", path: "dynamic/github-code-scanning/codeql", ref: "4b537be0a1") == nil)
        #expect(try await github.workflowFile(repository: "octo-org/app", path: "../secrets.yml", ref: "4b537be0a1") == nil)
        #expect(try await github.workflowFile(repository: "octo-org/app", path: ".github/workflows/ci.yml", ref: "main;rm") == nil)
        #expect(transport.requests.count == 2)
    }
}
