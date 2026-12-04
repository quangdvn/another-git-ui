import Foundation

/// API endpoints for github.com, GHE.com (`<name>.ghe.com`) and GitHub Enterprise Server hosts.
public struct GitHubHost: Sendable, Hashable {
    public let name: String
    public let restBase: URL
    public let graphQLURL: URL
    /// `X-GitHub-Api-Version`. A GHES server answers 400 to a version it doesn't include, and every one from 3.7
    /// on includes 2022-11-28. github.com and GHE.com take the current version.
    public let apiVersion: String

    public init?(_ name: String) {
        let rest: String
        let graphQL: String
        if name == "github.com" {
            rest = "https://api.github.com"
            graphQL = "https://api.github.com/graphql"
            apiVersion = GitHubClient.apiVersion
        } else if name.hasSuffix(".ghe.com") {
            rest = "https://api.\(name)"
            graphQL = "https://api.\(name)/graphql"
            apiVersion = GitHubClient.apiVersion
        } else {
            rest = "https://\(name)/api/v3"
            graphQL = "https://\(name)/api/graphql"
            apiVersion = "2022-11-28"
        }
        guard let restBase = URL(string: rest), let graphQLURL = URL(string: graphQL), restBase.host() != nil else {
            return nil
        }
        self.name = name
        self.restBase = restBase
        self.graphQLURL = graphQLURL
    }

    /// github.com itself, which gets GitHub's new features first; GHE.com and GHES servers are asked (`HostFeatures`).
    public var isGitHubCom: Bool {
        name == "github.com"
    }
}

/// One `x-ratelimit-*` reading. GitHub sends a separate budget per resource (`core`, `graphql`, `search`, …).
public struct RateLimit: Sendable, Equatable {
    public var resource: String
    public var limit: Int
    public var remaining: Int
    public var used: Int
    public var resetAt: Date

    init?(_ response: HTTPURLResponse) {
        guard
            let limit = response.value(forHTTPHeaderField: "x-ratelimit-limit").flatMap(Int.init),
            let remaining = response.value(forHTTPHeaderField: "x-ratelimit-remaining").flatMap(Int.init),
            let reset = response.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(TimeInterval.init)
        else {
            return nil
        }
        self.resource = response.value(forHTTPHeaderField: "x-ratelimit-resource") ?? "core"
        self.limit = limit
        self.remaining = remaining
        self.used = response.value(forHTTPHeaderField: "x-ratelimit-used").flatMap(Int.init) ?? limit - remaining
        self.resetAt = Date(timeIntervalSince1970: reset)
    }
}

public struct GraphQLError: Error, Sendable, Equatable, Decodable {
    public var message: String
    public var type: String?

    public init(message: String, type: String? = nil) {
        self.message = message
        self.type = type
    }
}

public enum GitHubError: Error, Sendable, Equatable, LocalizedError {
    /// Still 401 after reading a fresh token from gh.
    case unauthorized
    /// A SAML SSO org blocked the request; the URL authorizes the token (it expires after about an hour).
    case ssoRequired(URL)
    case rateLimited(resetAt: Date)
    case http(status: Int, message: String)
    case graphQL([GraphQLError])
    case decoding(String)
    /// A background merge (`merge-async`) ended as failed, with GitHub's reason.
    case mergeFailed(String)
    /// A background merge was still pending when the app stopped checking.
    case stillMerging

    public var errorDescription: String? {
        switch self {
        case .unauthorized: "GitHub rejected the token from gh. Sign in again with gh auth login."
        case .ssoRequired: "An organization requires single sign-on for this token."
        case .rateLimited(let resetAt): "GitHub's rate limit is used up until \(resetAt.formatted(date: .omitted, time: .shortened))."
        case .http(let status, let message): "GitHub returned HTTP \(status): \(message)"
        case .graphQL(let errors): "GitHub couldn't answer the query: \(errors.map(\.message).joined(separator: "; "))"
        case .decoding(let detail): "GitHub's response couldn't be read (\(detail))."
        case .mergeFailed(let reason): "GitHub couldn't merge: \(reason)"
        case .stillMerging: "GitHub is still merging. Reload the pull request in a minute to see the result."
        }
    }
}

/// Any JSON value, for responses whose content doesn't matter beyond success.
public enum JSONValue: Sendable, Equatable, Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }
}

extension JSONValue {
    /// Follows object keys, e.g. `data["addPullRequestReview", "pullRequestReview", "id"]`.
    public subscript(_ keys: String...) -> JSONValue? {
        var value: JSONValue? = self
        for key in keys {
            guard case .object(let object)? = value else { return nil }
            value = object[key]
        }
        return value
    }

    public var string: String? {
        if case .string(let value) = self { value } else { nil }
    }
}
