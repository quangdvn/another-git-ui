import Foundation

/// An issue or a pull request as a link to it shows it: its kind, title and state (M7).
public struct ReferenceSummary: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case issue
        case pullRequest
    }

    public enum State: Sendable, Equatable {
        case open
        /// A draft pull request.
        case draft
        case closed
        case merged
    }

    public var kind: Kind
    public var number: Int
    public var title: String
    public var url: URL
    public var state: State

    public init(kind: Kind, number: Int, title: String, url: URL, state: State) {
        self.kind = kind
        self.number = number
        self.title = title
        self.url = url
        self.state = state
    }
}

extension GitHubClient {
    /// Issues and pull requests by number, 100 aliased `issueOrPullRequest(number:)` a query, which costs one point. A
    /// number that names nothing the account can see comes back null, with a `NOT_FOUND` error beside the others, and is
    /// left out; so is one past GraphQL's 32-bit `Int`, which would fail the whole query.
    public func references(_ numbers: [Int], owner: String, name: String) async throws -> [Int: ReferenceSummary] {
        struct Node: Decodable {
            var __typename: String
            var number: Int
            var title: String
            var url: URL
            var state: String
            var isDraft: Bool?
        }
        struct Data: Decodable {
            var repository: [String: Node?]?
        }
        let valid = Set(numbers.filter { (1...Int(Int32.max)).contains($0) }).sorted()
        var found: [Int: ReferenceSummary] = [:]
        for start in stride(from: 0, to: valid.count, by: 100) {
            let batch = valid[start..<min(start + 100, valid.count)]
            let fields = batch.map { number in
                "r\(number): issueOrPullRequest(number: \(number)) { __typename ... on Issue { number title url state } ... on PullRequest { number title url state isDraft } }"
            }
            let document = "query References($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { \(fields.joined(separator: " ")) } }"
            let response = try await graphQL(document, variables: ["owner": .string(owner), "name": .string(name)], as: Data.self)
            for number in batch {
                guard let node = response.data.repository?["r\(number)"] ?? nil else { continue }
                let state: ReferenceSummary.State = switch node.state {
                case "MERGED": .merged
                case "CLOSED": .closed
                default: node.isDraft == true ? .draft : .open
                }
                found[number] = ReferenceSummary(kind: node.__typename == "PullRequest" ? .pullRequest : .issue, number: node.number,
                                                 title: node.title, url: node.url, state: state)
            }
        }
        return found
    }
}

/// A pattern a repository's admin set on GitHub, such as a tracker's issue keys (M7).
public struct RepositoryAutolink: Sendable, Equatable, Decodable {
    public var keyPrefix: String
    /// `<num>` takes what follows the prefix.
    public var urlTemplate: String
    /// Missing on older GitHub Enterprise servers, whose autolinks take letters too.
    public var isAlphanumeric: Bool?

    public init(keyPrefix: String, urlTemplate: String, isAlphanumeric: Bool?) {
        self.keyPrefix = keyPrefix
        self.urlTemplate = urlTemplate
        self.isAlphanumeric = isAlphanumeric
    }

    enum CodingKeys: String, CodingKey {
        case keyPrefix = "key_prefix"
        case urlTemplate = "url_template"
        case isAlphanumeric = "is_alphanumeric"
    }
}

extension GitHubClient {
    /// `GET /repos/{owner}/{name}/autolinks`, which only the repository's admins can read: anyone else gets 404 (or 403
    /// from an organization's policy), which means none can be read.
    public func repositoryAutolinks(owner: String, name: String) async throws -> [RepositoryAutolink] {
        do {
            let response = try await get("/repos/\(owner)/\(name)/autolinks")
            return try JSONDecoder().decode([RepositoryAutolink].self, from: response.body)
        } catch GitHubError.http(let status, _) where status == 404 || status == 403 {
            return []
        }
    }
}

