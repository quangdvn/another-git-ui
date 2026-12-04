import Foundation
@testable import GitHubAPI
import Testing

@Suite struct ReleasesTests {
    /// Tags go as variables; a tag without a release is left out, and more than 50 take another query.
    @Test func tagsGetTheirReleases() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
                {"data":{"repository":{
                  "r0":{"name":"Another Git UI 0.5.0","url":"https://github.com/octo/app/releases/tag/v0.5.0","isDraft":false,"isPrerelease":false,"isLatest":true},
                  "r1":null,
                  "r2":{"name":null,"url":"https://github.com/octo/app/releases/tag/v2%7D","isDraft":false,"isPrerelease":true,"isLatest":false}}}}
                """#, to: request)
        }
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }

        let found = try await github.releases(forTags: ["v0.5.0", "v0.4.0", "v2\"){ evil }", "v0.5.0"], owner: "octo", name: "app")

        #expect(found == [
            "v0.5.0": ReleaseSummary(name: "Another Git UI 0.5.0", url: URL(string: "https://github.com/octo/app/releases/tag/v0.5.0")!, isLatest: true),
            "v2\"){ evil }": ReleaseSummary(name: nil, url: URL(string: "https://github.com/octo/app/releases/tag/v2%7D")!, isPrerelease: true),
        ])
        let body = try JSONSerialization.jsonObject(with: try #require(transport.requests.first?.httpBody)) as? [String: Any]
        let query = body?["query"] as? String ?? ""
        #expect(!query.contains("evil") && query.contains("r2: release(tagName: $t2)") && !query.contains("$t3"))
        #expect((body?["variables"] as? [String: Any])?["t2"] as? String == "v2\"){ evil }")

        _ = try await github.releases(forTags: (0..<120).map { "v\($0)" }, owner: "octo", name: "app")
        #expect(transport.requests.count == 4)
        #expect(try await github.releases(forTags: [], owner: "octo", name: "app").isEmpty)
        #expect(transport.requests.count == 4)
    }
}
