import Foundation
import os

private let log = Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "GitHubAPI")

/// What an account's server offers beyond the basics. github.com and GHE.com get new features first; GHES often
/// later, so a view checks here before showing a feature instead of failing with a 404.
public struct HostFeatures: Sendable, Equatable {
    /// GitHub's stacked pull requests (`PullRequest.stack`).
    public var stacks: Bool
    /// Merge queues (`enqueuePullRequest`).
    public var mergeQueue: Bool
    /// Letting an agent merge a pull request once it's ready (`enablePullRequestAgentMerge`).
    public var agentMerge: Bool
    /// Cloud agent tasks (`GET /agents/tasks`), a preview that depends on the Copilot plan.
    public var agentTasks: Bool

    public init(stacks: Bool, mergeQueue: Bool, agentMerge: Bool, agentTasks: Bool) {
        self.stacks = stacks
        self.mergeQueue = mergeQueue
        self.agentMerge = agentMerge
        self.agentTasks = agentTasks
    }
}

extension GitHubClient {
    /// `__type(name:)` returns null for a type the server's schema lacks. Asking by name needs no `fields` lookup,
    /// so it stays clear of the two-lookups-per-query introspection limit. Measured on github.com: 1 point.
    static let hostFeaturesQuery = """
    query HostFeatures {
      stacks: __type(name: "PullRequestStack") { name }
      mergeQueue: __type(name: "EnqueuePullRequestInput") { name }
      agentMerge: __type(name: "EnablePullRequestAgentMergeInput") { name }
    }
    """

    func readHostFeatures() async throws -> HostFeatures {
        struct Named: Decodable { var name: String }
        struct Types: Decodable {
            var stacks: Named?
            var mergeQueue: Named?
            var agentMerge: Named?
        }
        let types = try await graphQL(Self.hostFeaturesQuery, as: Types.self).data
        let features = HostFeatures(
            stacks: types.stacks != nil,
            mergeQueue: types.mergeQueue != nil,
            agentMerge: types.agentMerge != nil,
            agentTasks: try await hasAgentTasks()
        )
        log.notice("host-features: stacks=\(features.stacks, privacy: .public) mergeQueue=\(features.mergeQueue, privacy: .public) agentMerge=\(features.agentMerge, privacy: .public) agentTasks=\(features.agentTasks, privacy: .public)")
        return features
    }

    /// 200 means the API is there. A server without it answers 404 (GHES) or 410, and an account without the
    /// Copilot plan it needs gets 403.
    private func hasAgentTasks() async throws -> Bool {
        do {
            _ = try await get("/agents/tasks", query: [URLQueryItem(name: "per_page", value: "1")])
            return true
        } catch GitHubError.http(let status, _) where [403, 404, 410].contains(status) {
            return false
        }
    }
}
