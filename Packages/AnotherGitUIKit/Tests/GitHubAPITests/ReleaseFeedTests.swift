import Foundation
import Testing
@testable import GitHubAPI

@Suite struct ReleaseFeedTests {
    static let release = #"{"tag_name":"v0.3.0","html_url":"https://github.com/quangdvn/another-git-ui/releases/tag/v0.3.0","name":"Another Git UI 0.3.0"}"#

    @Test func readsTheLatestReleaseWithoutAToken() async throws {
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(200, Self.release, headers: ["ETag": #"W/"abc""#], to: $0) }
        let answer = try await ReleaseFeed(transport: transport, userAgent: "AnotherGitUI/0.2.0").latest(etag: nil)
        #expect(answer == .release(LatestRelease(version: "0.3.0", url: URL(string: "https://github.com/quangdvn/another-git-ui/releases/tag/v0.3.0")!), etag: #"W/"abc""#))
        let request = try #require(transport.requests.first)
        #expect(request.url == ReleaseFeed.latestURL)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "AnotherGitUI/0.2.0")
        #expect(request.value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test func anUnchangedReleaseIsNotModified() async throws {
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(304, to: $0) }
        #expect(try await ReleaseFeed(transport: transport, userAgent: "AnotherGitUI/0.2.0").latest(etag: #"W/"abc""#) == .notModified)
        #expect(transport.requests.first?.value(forHTTPHeaderField: "If-None-Match") == #"W/"abc""#)
    }

    @Test func noReleaseYetIsNone() async throws {
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(404, #"{"message":"Not Found"}"#, to: $0) }
        #expect(try await ReleaseFeed(transport: transport, userAgent: "AnotherGitUI/0.2.0").latest(etag: nil) == .none)
    }
}
