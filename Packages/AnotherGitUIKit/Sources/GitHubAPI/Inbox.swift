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

    public enum Mergeable: String, Sendable, Codable {
        case mergeable = "MERGEABLE"
        case conflicting = "CONFLICTING"
        case unknown = "UNKNOWN"
    }

    /// GitHub's `mergeStateStatus`. `unknown` means GitHub hasn't worked it out yet; it does once asked.
    public enum MergeState: String, Sendable, Codable {
        case clean = "CLEAN"
        case hasHooks = "HAS_HOOKS"
        /// Mergeable, with checks that haven't passed.
        case unstable = "UNSTABLE"
        case blocked = "BLOCKED"
        case behind = "BEHIND"
        /// Conflicts with the base.
        case dirty = "DIRTY"
        case unknown = "UNKNOWN"
        case draft = "DRAFT"
    }

    /// The viewer's permission on the pull request's repository.
    public enum Permission: String, Sendable, Codable {
        case admin = "ADMIN"
        case maintain = "MAINTAIN"
        case write = "WRITE"
        case triage = "TRIAGE"
        case read = "READ"

        public var canMerge: Bool {
            self == .admin || self == .maintain || self == .write
        }
    }

    /// The viewer's latest review of the pull request.
    public struct ViewerReview: Sendable, Hashable, Codable {
        /// `APPROVED`, `CHANGES_REQUESTED`, `COMMENTED`, `DISMISSED` or `PENDING`.
        public var state: String
        public var submittedAt: Date?
        /// The commit it reviewed.
        public var commit: String?

        public init(state: String, submittedAt: Date?, commit: String?) {
            self.state = state
            self.submittedAt = submittedAt
            self.commit = commit
        }
    }

    /// When someone was asked to review: a user's or bot's login, or a team's slug.
    public struct ReviewRequestEvent: Sendable, Hashable, Codable {
        public var date: Date
        public var reviewer: String?
        public var isTeam: Bool

        public init(date: Date, reviewer: String?, isTeam: Bool) {
            self.date = date
            self.reviewer = reviewer
            self.isTeam = isTeam
        }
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
    /// Whether an app opened it, such as a coding agent or Dependabot (M9). Nil in a snapshot saved before it was read.
    public var authorIsBot: Bool?
    /// What the reviewers said, from each one's latest approval or request for changes: changes requested if any asks
    /// for them, else approved if any approves. GitHub's `reviewDecision` is nil wherever the base branch requires no
    /// reviews, whatever they said (M9).
    public var reviewersVerdict: ReviewDecision?
    public var reviewDecision: ReviewDecision?
    /// Nil when the head commit has no checks.
    public var checkState: CheckState?
    public var additions: Int
    public var deletions: Int
    public var commentCount: Int
    // Up Next's fields (M9). Optional, so a snapshot saved before them still decodes.
    public var createdAt: Date?
    public var baseRefName: String?
    public var headRefOid: String?
    public var mergeable: Mergeable?
    public var mergeState: MergeState?
    public var viewerPermission: Permission?
    public var viewerLatestReview: ViewerReview?
    /// The latest review requests, oldest first.
    public var reviewRequestEvents: [ReviewRequestEvent]?

    public init(
        id: String, number: Int, title: String, url: URL, isDraft: Bool, updatedAt: Date, repository: String,
        author: String?, authorAvatarURL: URL?, reviewDecision: ReviewDecision?, checkState: CheckState?,
        additions: Int, deletions: Int, commentCount: Int,
        createdAt: Date? = nil, baseRefName: String? = nil, headRefOid: String? = nil, mergeable: Mergeable? = nil,
        mergeState: MergeState? = nil, viewerPermission: Permission? = nil, viewerLatestReview: ViewerReview? = nil,
        reviewRequestEvents: [ReviewRequestEvent]? = nil, authorIsBot: Bool? = nil, reviewersVerdict: ReviewDecision? = nil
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
        self.createdAt = createdAt
        self.baseRefName = baseRefName
        self.headRefOid = headRefOid
        self.mergeable = mergeable
        self.mergeState = mergeState
        self.viewerPermission = viewerPermission
        self.viewerLatestReview = viewerLatestReview
        self.reviewRequestEvents = reviewRequestEvents
        self.authorIsBot = authorIsBot
        self.reviewersVerdict = reviewersVerdict
    }

    /// GitHub's review decision, or what the reviewers said where reviews aren't required.
    public var effectiveReviewDecision: ReviewDecision? {
        reviewDecision ?? reviewersVerdict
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
    /// What an inbox row shows, decoded by `Node`. The fields after `comments` rank Up Next (M9); with them, a section
    /// still costs 1 point (measured 2026-12-04).
    static let pullRequestFields = """
    id number title url isDraft createdAt updatedAt
    repository { nameWithOwner viewerPermission }
    author { __typename login avatarUrl(size: 64) }
    reviewDecision
    statusCheckRollup { state }
    additions deletions
    comments { totalCount }
    baseRefName headRefOid mergeable mergeStateStatus
    viewerLatestReview { state submittedAt commit { oid } }
    reviews(states: [APPROVED, CHANGES_REQUESTED], last: 20) { nodes { state author { login } } }
    timelineItems(itemTypes: [REVIEW_REQUESTED_EVENT], last: 5) {
      nodes { ... on ReviewRequestedEvent { createdAt requestedReviewer { __typename ... on User { login } ... on Bot { login } ... on Mannequin { login } ... on Team { slug } } } }
    }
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
        struct Repository: Decodable, Sendable { var nameWithOwner: String; var viewerPermission: String? }
        struct Author: Decodable, Sendable { var __typename: String?; var login: String; var avatarUrl: URL? }
        struct Rollup: Decodable, Sendable { var state: String }
        struct Count: Decodable, Sendable { var totalCount: Int }
        struct Review: Decodable, Sendable {
            struct Commit: Decodable, Sendable { var oid: String }
            var state: String
            var submittedAt: Date?
            var commit: Commit?
        }
        /// Approvals and requests for changes, oldest first. A dismissed one has the state `DISMISSED`, so it's not here.
        struct Reviews: Decodable, Sendable {
            struct Node: Decodable, Sendable {
                struct Author: Decodable, Sendable { var login: String }
                var state: String
                var author: Author?
            }
            var nodes: [Node?]

            /// Each reviewer's latest says it: `latestReviews` would give a later comment instead of an approval.
            var verdict: PullRequestSummary.ReviewDecision? {
                var latest: [String: String] = [:]
                for (index, node) in nodes.enumerated() {
                    guard let node else { continue }
                    latest[node.author?.login ?? "deleted \(index)"] = node.state
                }
                if latest.values.contains("CHANGES_REQUESTED") { return .changesRequested }
                return latest.values.contains("APPROVED") ? .approved : nil
            }
        }
        struct Timeline: Decodable, Sendable {
            struct Event: Decodable, Sendable {
                struct Reviewer: Decodable, Sendable {
                    var __typename: String
                    var login: String?
                    var slug: String?
                }
                var createdAt: Date?
                var requestedReviewer: Reviewer?
            }
            var nodes: [Event?]
        }

        var id: String?
        var number: Int?
        var title: String?
        var url: URL?
        var isDraft: Bool?
        var createdAt: Date?
        var updatedAt: Date?
        var repository: Repository?
        var author: Author?
        var reviewDecision: String?
        var statusCheckRollup: Rollup?
        var additions: Int?
        var deletions: Int?
        var comments: Count?
        var baseRefName: String?
        var headRefOid: String?
        var mergeable: String?
        var mergeStateStatus: String?
        var viewerLatestReview: Review?
        var reviews: Reviews?
        var timelineItems: Timeline?
        /// Asked for only by `openPullRequestSummaries`: `OPEN`, `CLOSED` or `MERGED`.
        var state: String?

        var summary: PullRequestSummary? {
            guard let id, let number, let title, let url, let updatedAt, let repository else {
                return nil
            }
            // An event for a reviewer deleted since has no reviewer, but still says when someone was asked.
            let events = timelineItems?.nodes.compactMap { event -> PullRequestSummary.ReviewRequestEvent? in
                guard let event, let date = event.createdAt else { return nil }
                let reviewer = event.requestedReviewer
                return PullRequestSummary.ReviewRequestEvent(
                    date: date, reviewer: reviewer?.login ?? reviewer?.slug, isTeam: reviewer?.__typename == "Team"
                )
            }
            return PullRequestSummary(
                id: id, number: number, title: title, url: url, isDraft: isDraft ?? false, updatedAt: updatedAt,
                repository: repository.nameWithOwner, author: author?.login, authorAvatarURL: author?.avatarUrl,
                reviewDecision: reviewDecision.flatMap(PullRequestSummary.ReviewDecision.init(rawValue:)),
                checkState: statusCheckRollup.flatMap { PullRequestSummary.CheckState(rawValue: $0.state) },
                additions: additions ?? 0, deletions: deletions ?? 0, commentCount: comments?.totalCount ?? 0,
                createdAt: createdAt, baseRefName: baseRefName, headRefOid: headRefOid,
                mergeable: mergeable.flatMap(PullRequestSummary.Mergeable.init(rawValue:)),
                mergeState: mergeStateStatus.flatMap(PullRequestSummary.MergeState.init(rawValue:)),
                viewerPermission: repository.viewerPermission.flatMap(PullRequestSummary.Permission.init(rawValue:)),
                viewerLatestReview: viewerLatestReview.map {
                    PullRequestSummary.ViewerReview(state: $0.state, submittedAt: $0.submittedAt, commit: $0.commit?.oid)
                },
                reviewRequestEvents: events,
                authorIsBot: author?.__typename.map { $0 == "Bot" },
                reviewersVerdict: reviews?.verdict
            )
        }
    }
}

/// A pull request named by its repository and number, as a notification names it.
public struct PullRequestReference: Sendable, Hashable {
    /// `owner/name`.
    public var repository: String
    public var number: Int

    public init(repository: String, number: Int) {
        self.repository = repository
        self.number = number
    }

    /// `owner/name#12` in lower case, which matches a notification to an inbox row whatever the case of its names.
    public var key: String {
        "\(repository.lowercased())#\(number)"
    }
}

extension PullRequestSummary {
    public var reference: PullRequestReference {
        PullRequestReference(repository: repository, number: number)
    }
}

extension GitHubClient {
    /// The open ones among these pull requests, read in one query of up to 100 aliases: 1 point (measured
    /// 2026-12-04). Names go in as variables, so a notification's text never becomes part of the query. A pull request
    /// that's gone or out of reach comes back null beside an error, and is left out.
    public func openPullRequestSummaries(_ references: [PullRequestReference]) async throws -> [PullRequestSummary] {
        var summaries: [PullRequestSummary] = []
        for start in stride(from: 0, to: references.count, by: 100) {
            let chunk = references[start..<min(start + 100, references.count)]
            var declarations: [String] = []
            var fields: [String] = []
            var variables: [String: GraphQLValue] = [:]
            for (index, reference) in chunk.enumerated() {
                let parts = reference.repository.split(separator: "/", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                declarations.append("$o\(index): String!, $n\(index): String!, $p\(index): Int!")
                fields.append("p\(index): repository(owner: $o\(index), name: $n\(index)) { pullRequest(number: $p\(index)) { state \(InboxQuery.pullRequestFields) } }")
                variables["o\(index)"] = .string(parts[0])
                variables["n\(index)"] = .string(parts[1])
                variables["p\(index)"] = .int(reference.number)
            }
            guard !fields.isEmpty else { continue }
            let document = "query OpenPullRequests(\(declarations.joined(separator: ", "))) {\n\(fields.joined(separator: "\n"))\n}"
            let response = try await graphQL(document, variables: variables, as: [String: OpenPullRequestsQuery.Repository?].self)
            summaries += response.data.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.compactMap { alias in
                guard let node = response.data[alias]??.pullRequest, node.state == "OPEN" else { return nil }
                return node.summary
            }
        }
        return summaries
    }
}

enum OpenPullRequestsQuery {
    struct Repository: Decodable, Sendable {
        var pullRequest: InboxQuery.Node?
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
