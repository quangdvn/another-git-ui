import Foundation

/// A pull request opened from a branch of the repository itself, not from a fork (CR-13).
public struct BranchPullRequest: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case open, draft, merged, closed
    }

    public var number: Int
    public var title: String
    public var url: URL
    public var state: State
    /// The branch it merges into (M8).
    public var base: String?
    /// Its head branch's last commit, as GitHub has it (M8's branch clean-up).
    public var head: String?

    public init(number: Int, title: String, url: URL, state: State, base: String? = nil, head: String? = nil) {
        self.number = number
        self.title = title
        self.url = url
        self.state = state
        self.base = base
        self.head = head
    }
}

/// What GitHub knows about some branches of one repository (CR-13).
public struct BranchPullRequests: Sendable, Equatable {
    public struct Branch: Sendable, Equatable {
        /// GitHub has a branch of that name.
        public var isOnGitHub: Bool
        /// Its open pull request, else the most recently updated merged or closed one.
        public var pullRequest: BranchPullRequest?

        public init(isOnGitHub: Bool, pullRequest: BranchPullRequest? = nil) {
            self.isOnGitHub = isOnGitHub
            self.pullRequest = pullRequest
        }
    }

    /// The repository's default branch.
    public var defaultBranch: String?
    /// Every branch looked up, by its name on GitHub.
    public var branches: [String: Branch]
    /// The points the lookup cost.
    public var cost: Int

    public init(defaultBranch: String?, branches: [String: Branch], cost: Int = 0) {
        self.defaultBranch = defaultBranch
        self.branches = branches
        self.cost = cost
    }
}

extension GitHubClient {
    /// Up to 50 branches per query, which costs one point: whether each is on GitHub, and its pull request. Branch
    /// names travel as variables, never in the document.
    public func branchPullRequests(_ names: [String], owner: String, name: String) async throws -> BranchPullRequests {
        var seen = Set<String>()
        let unique = names.filter { !$0.isEmpty && seen.insert($0).inserted }
        var result = BranchPullRequests(defaultBranch: nil, branches: [:])
        // At least one query, for the default branch.
        for start in stride(from: 0, to: max(unique.count, 1), by: 50) {
            let batch = Array(unique[start..<min(start + 50, unique.count)])
            let response = try await graphQL(BranchPullRequestsQuery.document(count: batch.count),
                                              variables: BranchPullRequestsQuery.variables(batch, owner: owner, name: name),
                                              as: BranchPullRequestsQuery.Data.self)
            let fields = response.data.repository ?? [:]
            result.defaultBranch = result.defaultBranch ?? fields["defaultBranchRef"]??.name
            result.cost += response.data.rateLimit?.cost ?? 0
            for (index, branch) in batch.enumerated() {
                result.branches[branch] = BranchPullRequests.Branch(
                    isOnGitHub: fields["r\(index)"]??.name != nil,
                    pullRequest: BranchPullRequestsQuery.choose(fields["p\(index)"]??.nodes ?? [])
                )
            }
        }
        return result
    }
}

enum BranchPullRequestsQuery {
    static func document(count: Int) -> String {
        let parameters = (0..<count).map { ", $h\($0): String!, $q\($0): String!" }.joined()
        let fields = (0..<count).map { index in
            "r\(index): ref(qualifiedName: $q\(index)) { name } " +
                "p\(index): pullRequests(headRefName: $h\(index), states: [OPEN, MERGED, CLOSED], first: 5, orderBy: {field: UPDATED_AT, direction: DESC}) " +
                "{ nodes { number title url state isDraft isCrossRepository baseRefName headRefOid } }"
        }
        return "query BranchPullRequests($owner: String!, $name: String!\(parameters)) { " +
            "repository(owner: $owner, name: $name) { defaultBranchRef { name } \(fields.joined(separator: " ")) } " +
            "rateLimit { cost remaining } }"
    }

    static func variables(_ branches: [String], owner: String, name: String) -> [String: GraphQLValue] {
        var variables: [String: GraphQLValue] = ["owner": .string(owner), "name": .string(name)]
        for (index, branch) in branches.enumerated() {
            variables["h\(index)"] = .string(branch)
            variables["q\(index)"] = .string("refs/heads/\(branch)")
        }
        return variables
    }

    /// The open pull request, else the most recently updated one; never one from a fork that reuses the name.
    static func choose(_ nodes: [Node]) -> BranchPullRequest? {
        let own = nodes.filter { !$0.isCrossRepository }
        guard let node = own.first(where: { $0.state == "OPEN" }) ?? own.first else { return nil }
        let state: BranchPullRequest.State = switch node.state {
        case "OPEN": node.isDraft ? .draft : .open
        case "MERGED": .merged
        default: .closed
        }
        return BranchPullRequest(number: node.number, title: node.title, url: node.url, state: state, base: node.baseRefName, head: node.headRefOid)
    }

    struct Node: Decodable, Sendable {
        var number: Int
        var title: String
        var url: URL
        var state: String
        var isDraft: Bool
        var isCrossRepository: Bool
        var baseRefName: String?
        var headRefOid: String?
    }

    /// `defaultBranchRef` and each `r<i>` have a name; each `p<i>` has nodes.
    struct Field: Decodable, Sendable {
        var name: String?
        var nodes: [Node]?
    }

    struct Data: Decodable, Sendable {
        var repository: [String: Field?]?
        var rateLimit: InboxQuery.RateLimitInfo?
    }
}
