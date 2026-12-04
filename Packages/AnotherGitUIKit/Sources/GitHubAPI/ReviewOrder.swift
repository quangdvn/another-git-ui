import Foundation

/// The paths of a repository's most recently updated open pull requests, for "touched by N open PRs" (M9).
public struct OpenPullRequestPaths: Sendable, Equatable {
    /// Each pull request's changed paths, the first 100 of them, by number.
    public var byNumber: [Int: [String]]
    /// What the query cost, in points.
    public var cost: Int?

    public init(byNumber: [Int: [String]], cost: Int? = nil) {
        self.byNumber = byNumber
        self.cost = cost
    }
}

extension GitHubClient {
    /// How many open pull requests "touched by N open PRs" counts among: together their paths cost 1 point, and took
    /// 1.3–2.1 s on repositories with about 3,000 open ones.
    public static let openPullRequestCount = 50

    /// The `.gitattributes` at the repository's root at `commit`, or nil when there's none, or when GraphQL cut its text
    /// at 512,000 bytes, which would lose its last rules. A fork's pull request head can be read from the base repository.
    public func gitAttributes(repository: String, commit: String) async throws -> String? {
        struct Data: Decodable, Sendable {
            struct Repository: Decodable, Sendable {
                struct File: Decodable, Sendable {
                    var text: String?
                    var isBinary: Bool?
                    var isTruncated: Bool?
                }

                var file: File?
            }

            var repository: Repository?
        }
        let parts = repository.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else {
            throw GitHubError.decoding("expected owner/name, got \(repository)")
        }
        let document = """
        query GitAttributes($owner: String!, $name: String!, $expression: String!) {
          repository(owner: $owner, name: $name) {
            file: object(expression: $expression) { ... on Blob { text isBinary isTruncated } }
          }
        }
        """
        let variables: [String: GraphQLValue] = [
            "owner": .string(parts[0]), "name": .string(parts[1]), "expression": .string("\(commit):.gitattributes"),
        ]
        let response = try await graphQL(document, variables: variables, as: Data.self)
        guard let found = response.data.repository else {
            throw GitHubError.graphQL(response.errors)
        }
        guard let file = found.file, file.isBinary != true, file.isTruncated != true else { return nil }
        return file.text
    }

    /// The paths each of the repository's `count` most recently updated open pull requests changes.
    public func openPullRequestPaths(repository: String, count: Int = openPullRequestCount) async throws -> OpenPullRequestPaths {
        struct Data: Decodable, Sendable {
            struct Repository: Decodable, Sendable {
                struct PullRequests: Decodable, Sendable {
                    struct Node: Decodable, Sendable {
                        struct Files: Decodable, Sendable {
                            struct File: Decodable, Sendable { var path: String }
                            var nodes: [File?]?
                        }

                        var number: Int
                        var files: Files?
                    }

                    var nodes: [Node?]?
                }

                var pullRequests: PullRequests
            }

            struct RateLimit: Decodable, Sendable { var cost: Int }

            var repository: Repository?
            var rateLimit: RateLimit?
        }
        let parts = repository.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else {
            throw GitHubError.decoding("expected owner/name, got \(repository)")
        }
        let document = """
        query OpenPullRequestPaths($owner: String!, $name: String!, $count: Int!) {
          repository(owner: $owner, name: $name) {
            pullRequests(states: OPEN, first: $count, orderBy: {field: UPDATED_AT, direction: DESC}) {
              nodes { number files(first: 100) { nodes { path } } }
            }
          }
          rateLimit { cost }
        }
        """
        let variables: [String: GraphQLValue] = ["owner": .string(parts[0]), "name": .string(parts[1]), "count": .int(count)]
        let response = try await graphQL(document, variables: variables, as: Data.self)
        guard let found = response.data.repository else {
            throw GitHubError.graphQL(response.errors)
        }
        var byNumber: [Int: [String]] = [:]
        for node in (found.pullRequests.nodes ?? []).compactMap(\.self) {
            byNumber[node.number] = (node.files?.nodes ?? []).compactMap { $0?.path }
        }
        return OpenPullRequestPaths(byNumber: byNumber, cost: response.data.rateLimit?.cost)
    }
}
