import Foundation
import Testing
@testable import GitHubAPI

@Suite struct AsyncMergeTests {
    static let pending = #"{"status":"pending","details":{"message":"Merge request accepted","uuid":"6d8f-41aa","merge_method":"squash","merge_action":"direct_merge","expected_head_sha":"abc","bypass_rules":false}}"#

    func client(_ transport: FakeHTTPTransport) -> GitHubClient {
        GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" }
    }

    @Test func asksForADirectMergeOfTheHeadTheUserSaw() async throws {
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(202, Self.pending, to: $0) }
        let merge = try await client(transport).requestMerge(repository: "o/r", number: 7, method: .squash, headOid: "abc", bypassRules: false)
        #expect(merge == AsyncMerge(status: .pending, id: "6d8f-41aa", message: "Merge request accepted"))

        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString == "https://api.github.com/repos/o/r/pulls/7/merge-async")
        let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        #expect(body["sha"] as? String == "abc")
        #expect(body["merge_method"] as? String == "squash")
        #expect(body["merge_action"] as? String == "direct_merge")
        #expect(body["bypass_rules"] as? Bool == false)
    }

    @Test(arguments: [
        pending,
        #"{"message":"A merge request is already pending","uuid":"6d8f-41aa"}"#,
    ])
    func aMergeAlreadyPendingIsReturnedToPoll(body: String) async throws {
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(409, body, to: $0) }
        let merge = try await client(transport).requestMerge(repository: "o/r", number: 7, method: .merge, headOid: "abc", bypassRules: false)
        #expect(merge?.status == .pending)
        #expect(merge?.id == "6d8f-41aa")
    }

    @Test func aServerWithoutAsyncMergeIsAskedOnce() async throws {
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(404, #"{"message":"Not Found"}"#, to: $0) }
        let github = client(transport)
        #expect(try await github.requestMerge(repository: "o/r", number: 7, method: .merge, headOid: "abc", bypassRules: false) == nil)
        #expect(try await github.requestMerge(repository: "o/r", number: 8, method: .merge, headOid: "def", bypassRules: false) == nil)
        #expect(transport.requests.count == 1)
    }

    @Test func aPullRequestThatCantMergeShowsGitHubsMessage() async throws {
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(400, #"{"message":"Pull request is in draft state"}"#, to: $0) }
        await #expect(throws: GitHubError.http(status: 400, message: "Pull request is in draft state")) {
            try await client(transport).requestMerge(repository: "o/r", number: 7, method: .merge, headOid: "abc", bypassRules: false)
        }
    }

    @Test func pollingReadsTheMergeCommit() async throws {
        let transport = FakeHTTPTransport {
            HTTPURLResponse.reply(200, #"{"status":"merged","details":{"message":"Pull request merged","sha":"f00d"}}"#, to: $0)
        }
        let merge = try await client(transport).asyncMerge(repository: "o/r", number: 7, id: "6d8f-41aa")
        #expect(merge == AsyncMerge(status: .merged, message: "Pull request merged", commit: "f00d"))
        #expect(transport.requests.first?.url?.absoluteString == "https://api.github.com/repos/o/r/pulls/7/merge-async/6d8f-41aa")
    }

    @Test func anIDThatIsntAUUIDIsntPutInAPath() async {
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(200, "{}", to: $0) }
        await #expect(throws: GitHubError.self) {
            try await client(transport).asyncMerge(repository: "o/r", number: 7, id: "../../user")
        }
        #expect(transport.requests.isEmpty)
    }
}
