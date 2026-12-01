import Foundation
import Testing
@testable import GitHubAPI

@Suite struct PullRequestFilesTests {
    @Test func pagesThroughEveryFileAndParsesPatches() async throws {
        let pages = [
            #"[{"filename":"Sources/A.swift","status":"modified","additions":1,"deletions":1,"patch":"@@ -1 +1 @@\n-a\n+b"},"#
                + #"{"filename":"logo.png","status":"added","additions":0,"deletions":0}]"#,
            #"[{"filename":"Sources/New.swift","previous_filename":"Sources/Old.swift","status":"renamed","additions":0,"deletions":0}]"#,
        ]
        let transport = FakeHTTPTransport { request in
            let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page" }?.value
            return HTTPURLResponse.reply(200, pages[(Int(page ?? "1") ?? 1) - 1], to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
        let files = try await github.pullRequestFiles(repository: "octo-org/app", number: 42, perPage: 2)

        #expect(files.map(\.path) == ["Sources/A.swift", "logo.png", "Sources/New.swift"])
        #expect(files[0].hunks?.first?.lines.map(\.text) == ["a", "b"])
        #expect(files[1].hunks == nil)
        #expect(files[2].previousPath == "Sources/Old.swift")
        #expect(transport.requests.count == 2)
        #expect(transport.requests.first?.url?.path() == "/repos/octo-org/app/pulls/42/files")
    }
}
