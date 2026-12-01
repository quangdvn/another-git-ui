import Foundation

/// A pull request as listed in the inbox. Flat and `Codable` so it can be cached.
public struct PullRequestSummary: Sendable, Hashable, Codable, Identifiable {
    public enum ReviewDecision: String, Sendable, Codable {
        case approved = "APPROVED"
        case changesRequested = "CHANGES_REQUESTED"
        case reviewRequired = "REVIEW_REQUIRED"
    }

    public enum CheckState: String, Sendable, Codable {
        case success = "SUCCESS"
        case failure = "FAILURE"
        case error = "ERROR"
        case pending = "PENDING"
        case expected = "EXPECTED"
    }

    public var id: String
    public var number: Int
    public var title: String
    public var url: URL
    public var isDraft: Bool
    public var updatedAt: Date
    /// `owner/name`.
    public var repository: String
    /// Nil when the author's account was deleted.
    public var author: String?
    public var authorAvatarURL: URL?
    public var reviewDecision: ReviewDecision?
    /// Nil when the head commit has no checks.
    public var checkState: CheckState?
    public var additions: Int
    public var deletions: Int
    public var commentCount: Int

    public init(
        id: String, number: Int, title: String, url: URL, isDraft: Bool, updatedAt: Date, repository: String,
        author: String?, authorAvatarURL: URL?, reviewDecision: ReviewDecision?, checkState: CheckState?,
        additions: Int, deletions: Int, commentCount: Int
    ) {
        self.id = id
        self.number = number
        self.title = title
        self.url = url
        self.isDraft = isDraft
        self.updatedAt = updatedAt
        self.repository = repository
        self.author = author
        self.authorAvatarURL = authorAvatarURL
        self.reviewDecision = reviewDecision
        self.checkState = checkState
        self.additions = additions
        self.deletions = deletions
        self.commentCount = commentCount
    }
}

public enum InboxSection: String, Sendable, Codable, CaseIterable, Identifiable {
    case reviewRequested
    case authored
    case assigned
    case mentioned

    public var id: Self { self }

    public var title: String {
        switch self {
        case .reviewRequested: "Review requests"
        case .authored: "My pull requests"
        case .assigned: "Assigned to me"
        case .mentioned: "Mentions"
        }
    }

    /// `review-requested:@me` includes team requests. Open, non-archived PRs only, newest activity first.
    var searchQuery: String {
        let qualifier = switch self {
        case .reviewRequested: "review-requested:@me"
        case .authored: "author:@me"
        case .assigned: "assignee:@me"
        case .mentioned: "mentions:@me"
        }
        return "is:pr is:open archived:false sort:updated-desc \(qualifier)"
    }
}

public struct Inbox: Sendable, Codable, Equatable {
    public struct Section: Sendable, Codable, Equatable {
        /// GitHub's `issueCount`: the full total, even when only the first page is listed.
        public var totalCount: Int
        public var pullRequests: [PullRequestSummary]

        public init(totalCount: Int, pullRequests: [PullRequestSummary]) {
            self.totalCount = totalCount
            self.pullRequests = pullRequests
        }
    }

    public var sections: [InboxSection: Section]
    public var fetchedAt: Date

    public init(sections: [InboxSection: Section], fetchedAt: Date) {
        self.sections = sections
        self.fetchedAt = fetchedAt
    }

    public subscript(section: InboxSection) -> Section {
        sections[section] ?? Section(totalCount: 0, pullRequests: [])
    }
}

public struct InboxResult: Sendable {
    public var inbox: Inbox
    /// GraphQL points spent: 1 per section, so 4 for a full refresh.
    public var cost: Int
    public var remaining: Int
    public var ssoPartialOrganizations: [String]
    public var errors: [GraphQLError]

    public init(inbox: Inbox, cost: Int, remaining: Int, ssoPartialOrganizations: [String] = [], errors: [GraphQLError] = []) {
        self.inbox = inbox
        self.cost = cost
        self.remaining = remaining
        self.ssoPartialOrganizations = ssoPartialOrganizations
        self.errors = errors
    }
}

extension GitHubClient {
    /// The four inbox sections, one search query each, sent concurrently. GitHub resolves aliased
    /// searches one after another, so a single combined query took ~4 s where one search takes ~1.3 s
    /// (measured 2026-12-01). Costs 1 point per section.
    public func inbox(first: Int = 50) async throws -> InboxResult {
        try await withThrowingTaskGroup(of: (InboxSection, GraphQLResponse<InboxQuery.Data>).self) { group in
            for section in InboxSection.allCases {
                group.addTask {
                    let variables: [String: GraphQLValue] = ["query": .string(section.searchQuery), "first": .int(first)]
                    return (section, try await self.graphQL(InboxQuery.document, variables: variables, as: InboxQuery.Data.self))
                }
            }
            var sections: [InboxSection: Inbox.Section] = [:]
            var cost = 0
            var remaining: Int?
            var partial: Set<String> = []
            var errors: [GraphQLError] = []
            for try await (section, response) in group {
                sections[section] = response.data.search.section
                cost += response.data.rateLimit?.cost ?? 0
                if let left = response.data.rateLimit?.remaining {
                    remaining = min(remaining ?? left, left)
                }
                partial.formUnion(response.ssoPartialOrganizations)
                errors += response.errors
            }
            return InboxResult(
                inbox: Inbox(sections: sections, fetchedAt: Date()),
                cost: cost,
                remaining: remaining ?? 0,
                ssoPartialOrganizations: partial.sorted(),
                errors: errors
            )
        }
    }
}

extension GitHubClient {
    /// One pull request's inbox row, for a pull request opened by link rather than from the inbox. Costs 1 point.
    public func pullRequestSummary(repository: String, number: Int) async throws -> PullRequestSummary {
        let parts = repository.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else {
            throw GitHubError.decoding("expected owner/name, got \(repository)")
        }
        let variables: [String: GraphQLValue] = ["owner": .string(parts[0]), "name": .string(parts[1]), "number": .int(number)]
        let response = try await graphQL(PullRequestSummaryQuery.document, variables: variables, as: PullRequestSummaryQuery.Data.self)
        guard let summary = response.data.repository?.pullRequest?.summary else {
            throw GitHubError.graphQL(response.errors.isEmpty ? [GraphQLError(message: "Pull request \(repository)#\(number) wasn't found.")] : response.errors)
        }
        return summary
    }
}

enum InboxQuery {
    /// What an inbox row shows, decoded by `Node`.
    static let pullRequestFields = """
    id number title url isDraft updatedAt
    repository { nameWithOwner }
    author { login avatarUrl(size: 64) }
    reviewDecision
    statusCheckRollup { state }
    additions deletions
    comments { totalCount }
    """

    static let document = """
    query InboxSection($query: String!, $first: Int!) {
      search(query: $query, type: ISSUE, first: $first) {
        issueCount
        nodes {
          ... on PullRequest {
            \(pullRequestFields)
          }
        }
      }
      rateLimit { cost remaining }
    }
    """

    struct Data: Decodable, Sendable {
        var search: Connection
        var rateLimit: RateLimitInfo?
    }

    struct RateLimitInfo: Decodable, Sendable {
        var cost: Int
        var remaining: Int
    }

    struct Connection: Decodable, Sendable {
        var issueCount: Int
        var nodes: [Node?]

        var section: Inbox.Section {
            Inbox.Section(totalCount: issueCount, pullRequests: nodes.compactMap { $0?.summary })
        }
    }

    /// Every field is optional: a non-PR search hit decodes as an empty object and is skipped.
    struct Node: Decodable, Sendable {
        struct Repository: Decodable, Sendable { var nameWithOwner: String }
        struct Author: Decodable, Sendable { var login: String; var avatarUrl: URL? }
        struct Rollup: Decodable, Sendable { var state: String }
        struct Count: Decodable, Sendable { var totalCount: Int }

        var id: String?
        var number: Int?
        var title: String?
        var url: URL?
        var isDraft: Bool?
        var updatedAt: Date?
        var repository: Repository?
        var author: Author?
        var reviewDecision: String?
        var statusCheckRollup: Rollup?
        var additions: Int?
        var deletions: Int?
        var comments: Count?

        var summary: PullRequestSummary? {
            guard let id, let number, let title, let url, let updatedAt, let repository else {
                return nil
            }
            return PullRequestSummary(
                id: id, number: number, title: title, url: url, isDraft: isDraft ?? false, updatedAt: updatedAt,
                repository: repository.nameWithOwner, author: author?.login, authorAvatarURL: author?.avatarUrl,
                reviewDecision: reviewDecision.flatMap(PullRequestSummary.ReviewDecision.init(rawValue:)),
                checkState: statusCheckRollup.flatMap { PullRequestSummary.CheckState(rawValue: $0.state) },
                additions: additions ?? 0, deletions: deletions ?? 0, commentCount: comments?.totalCount ?? 0
            )
        }
    }
}

enum PullRequestSummaryQuery {
    static let document = """
    query PullRequestSummary($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) {
          \(InboxQuery.pullRequestFields)
        }
      }
    }
    """

    struct Data: Decodable, Sendable {
        struct Repository: Decodable, Sendable {
            var pullRequest: InboxQuery.Node?
        }

        var repository: Repository?
    }
}
