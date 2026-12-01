import Foundation

/// A pull request GitHub links to a commit: the first one, usually the one that merged it.
public struct CommitPullRequest: Sendable, Equatable, Decodable {
    public var number: Int
    public var title: String
    public var url: URL
    public var state: String

    public init(number: Int, title: String, url: URL, state: String) {
        self.number = number
        self.title = title
        self.url = url
        self.state = state
    }
}

extension GitHubClient {
    /// The pull request behind each commit, by `Commit.associatedPullRequests`, 100 commits per query (one aliased
    /// `object(oid:)` each), which costs one point. Commits GitHub doesn't have, such as unpushed ones, are left out.
    public func pullRequests(forCommits ids: [String], owner: String, name: String) async throws -> [String: CommitPullRequest] {
        struct Commit: Decodable {
            struct Connection: Decodable {
                var nodes: [CommitPullRequest]
            }

            var associatedPullRequests: Connection?
        }
        struct Data: Decodable {
            var repository: [String: Commit?]?
        }
        // The IDs go into the document itself, so only object IDs get through.
        let valid = ids.filter { ($0.count == 40 || $0.count == 64) && $0.allSatisfy { $0.isHexDigit && !$0.isUppercase } }
        var pullRequests: [String: CommitPullRequest] = [:]
        for start in stride(from: 0, to: valid.count, by: 100) {
            let batch = Array(valid[start..<min(start + 100, valid.count)])
            let fields = batch.enumerated().map { index, id in
                "c\(index): object(oid: \"\(id)\") { ... on Commit { associatedPullRequests(first: 1) { nodes { number title url state } } } }"
            }
            let document = "query CommitPullRequests($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { \(fields.joined(separator: " ")) } }"
            let response = try await graphQL(document, variables: ["owner": .string(owner), "name": .string(name)], as: Data.self)
            for (index, id) in batch.enumerated() {
                if let pullRequest = response.data.repository?["c\(index)"]??.associatedPullRequests?.nodes.first {
                    pullRequests[id] = pullRequest
                }
            }
        }
        return pullRequests
    }
}
