import Foundation
import Synchronization
import Testing
@testable import GitHubAPI

@Suite struct HostFeaturesTests {
    static let allTypes = #"{"data":{"stacks":{"name":"PullRequestStack"},"mergeQueue":{"name":"EnqueuePullRequestInput"},"agentMerge":{"name":"EnablePullRequestAgentMergeInput"}}}"#
    static let noTypes = #"{"data":{"stacks":null,"mergeQueue":null,"agentMerge":null}}"#

    func client(_ host: String, _ transport: FakeHTTPTransport) throws -> GitHubClient {
        GitHubClient(host: try #require(GitHubHost(host)), transport: transport) { _ in "gho_TEST" }
    }

    @Test func githubComHasEveryFeature() async throws {
        let transport = FakeHTTPTransport { request in
            request.url?.path == "/graphql"
                ? HTTPURLResponse.reply(200, Self.allTypes, to: request)
                : HTTPURLResponse.reply(200, #"{"tasks":[]}"#, to: request)
        }
        let features = try await client("github.com", transport).hostFeatures()
        #expect(features == HostFeatures(stacks: true, mergeQueue: true, agentMerge: true, agentTasks: true))
        #expect(transport.requests.compactMap(\.url?.absoluteString).contains("https://api.github.com/agents/tasks?per_page=1"))
    }

    @Test func anEnterpriseServerWithoutThemHasNone() async throws {
        let transport = FakeHTTPTransport { request in
            request.url?.path == "/api/graphql"
                ? HTTPURLResponse.reply(200, Self.noTypes, to: request)
                : HTTPURLResponse.reply(404, #"{"message":"Not Found"}"#, to: request)
        }
        let features = try await client("git.example.com", transport).hostFeatures()
        #expect(features == HostFeatures(stacks: false, mergeQueue: false, agentMerge: false, agentTasks: false))
        #expect(transport.requests.compactMap(\.url?.absoluteString).contains("https://git.example.com/api/v3/agents/tasks?per_page=1"))
    }

    @Test func anAccountWithoutTheCopilotPlanHasNoAgentTasks() async throws {
        let transport = FakeHTTPTransport { request in
            request.url?.path == "/graphql"
                ? HTTPURLResponse.reply(200, Self.allTypes, to: request)
                : HTTPURLResponse.reply(403, #"{"message":"Resource not accessible"}"#, to: request)
        }
        #expect(try await client("github.com", transport).hostFeatures().agentTasks == false)
    }

    @Test func concurrentCallersShareOneReadThatLastsTheLaunch() async throws {
        let transport = FakeHTTPTransport { request in
            try await Task.sleep(for: .milliseconds(30))
            return request.url?.path == "/graphql"
                ? HTTPURLResponse.reply(200, Self.allTypes, to: request)
                : HTTPURLResponse.reply(200, #"{"tasks":[]}"#, to: request)
        }
        let github = try client("github.com", transport)
        async let first = github.hostFeatures()
        async let second = github.hostFeatures()
        async let third = github.hostFeatures()
        let all = try await [first, second, third]
        #expect(Set(all.map(\.stacks)) == [true])
        _ = try await github.hostFeatures()
        #expect(transport.requests.count == 2)
    }

    @Test func aFailedReadIsTriedAgain() async throws {
        let calls = Mutex(0)
        let transport = FakeHTTPTransport { request in
            guard request.url?.path == "/graphql" else {
                return HTTPURLResponse.reply(200, #"{"tasks":[]}"#, to: request)
            }
            let call = calls.withLock { $0 += 1; return $0 }
            return call == 1
                ? HTTPURLResponse.reply(502, #"{"message":"Server Error"}"#, to: request)
                : HTTPURLResponse.reply(200, Self.allTypes, to: request)
        }
        let github = try client("github.com", transport)
        await #expect(throws: GitHubError.self) { try await github.hostFeatures() }
        #expect(try await github.hostFeatures().mergeQueue)
    }
}
