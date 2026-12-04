import Foundation

/// Everything the PR page shows, from one GraphQL query (1 point, measured 2026-12-01).
public struct PullRequestDetail: Sendable, Equatable, Identifiable {
    public enum State: String, Sendable {
        case open = "OPEN"
        case closed = "CLOSED"
        case merged = "MERGED"
    }

    public enum MergeMethod: String, Sendable, CaseIterable {
        case merge = "MERGE"
        case squash = "SQUASH"
        case rebase = "REBASE"
    }

    public enum Mergeable: String, Sendable {
        case mergeable = "MERGEABLE"
        case conflicting = "CONFLICTING"
        case unknown = "UNKNOWN"
    }

    public struct File: Sendable, Equatable, Identifiable {
        public var path: String
        public var additions: Int
        public var deletions: Int
        /// `PatchStatus`: ADDED, DELETED, RENAMED, COPIED, MODIFIED or CHANGED.
        public var changeType: String
        public var isViewed: Bool
        public var id: String { path }
    }

    public struct Comment: Sendable, Equatable, Identifiable {
        public var id: String
        public var author: String?
        public var authorAvatarURL: URL?
        /// The Markdown source, for previews.
        public var body: String
        /// GitHub's rendered (and sanitized) HTML.
        public var bodyHTML: String
        public var createdAt: Date
        /// An app wrote it: every app's author is a `Bot` (M9).
        public var authorIsBot = false
        /// Copilot's code review wrote it; only read where the server has the field (`HostFeatures.copilotReview`).
        public var isCopilotReview = false
        public var copilotSeverity: CopilotSeverity? = nil
        /// Hidden on GitHub, as spam, off-topic or outdated, so its suggestion isn't offered (M9).
        public var isMinimized = false
    }

    /// How much Copilot's code review thinks a comment matters (`CopilotCodeReviewSeverity`).
    public enum CopilotSeverity: String, Sendable, CaseIterable {
        case low = "LOW"
        case medium = "MEDIUM"
        case high = "HIGH"
    }

    public struct ReviewThread: Sendable, Equatable, Identifiable {
        public var id: String
        public var path: String
        /// Nil when the thread is outdated and its line no longer exists.
        public var line: Int?
        public var startLine: Int?
        /// `LEFT` (the old file) or `RIGHT` (the new file).
        public var side: String
        public var isResolved: Bool
        public var isOutdated: Bool
        public var viewerCanResolve: Bool
        public var viewerCanReply: Bool
        public var comments: [Comment]
        /// The side of a multi-line comment's first line, when it has one (M9).
        public var startSide: String? = nil
    }

    public struct Review: Sendable, Equatable {
        public var author: String?
        /// `PullRequestReviewState`: COMMENTED, APPROVED, CHANGES_REQUESTED, DISMISSED or PENDING.
        public var state: String
        public var submittedAt: Date?
    }

    public struct Check: Sendable, Equatable, Identifiable {
        public enum Outcome: Sendable, Equatable {
            case success, failure, pending, neutral, skipped
        }

        public var id: String
        public var name: String
        public var outcome: Outcome
        public var url: URL?
        /// The Actions job ID, which has a log. Nil for statuses and for other apps' check runs (such as GitGuardian's),
        /// whose results live on their own site (BF-19).
        public var jobID: Int?
        /// The Actions run the job belongs to.
        public var workflowRunID: Int? = nil
    }

    public var id: String
    public var number: Int
    public var title: String
    public var url: URL
    public var repository: String
    public var state: State
    public var isDraft: Bool
    /// GitHub doesn't let authors approve their own pull request.
    public var viewerDidAuthor: Bool
    public var author: String?
    public var authorAvatarURL: URL?
    public var createdAt: Date
    public var updatedAt: Date
    public var baseRef: String
    public var headRef: String
    public var headOid: String
    public var mergeable: Mergeable
    /// `MergeStateStatus`: CLEAN, BLOCKED, BEHIND, DIRTY, UNSTABLE, HAS_HOOKS or UNKNOWN.
    public var mergeStateStatus: String
    /// The methods the repository allows, in GitHub's order.
    public var allowedMergeMethods: [MergeMethod]
    public var defaultMergeMethod: MergeMethod?
    public var autoMergeAllowed: Bool
    public var autoMergeEnabled: Bool
    public var viewerCanEnableAutoMerge: Bool
    public var viewerCanDisableAutoMerge: Bool
    /// Editing the pull request. Its author always can, so this doesn't mean the viewer can merge.
    public var viewerCanUpdate: Bool
    /// The viewer's permission on the base repository: `ADMIN`, `MAINTAIN`, `WRITE`, `TRIAGE` or `READ`.
    public var viewerPermission: String? = nil
    /// Admins can merge past the branch's rules.
    public var viewerCanMergeAsAdmin = false
    public var reviewDecision: PullRequestSummary.ReviewDecision?
    public var additions: Int
    public var deletions: Int
    public var changedFiles: Int
    public var bodyHTML: String
    /// The description as plain text, for a summary.
    public var bodyText: String = ""
    public var requestedReviewers: [String]
    public var latestReviews: [Review]
    public var files: [File]
    public var fileCount: Int
    public var threads: [ReviewThread]
    public var threadCount: Int
    public var checkState: PullRequestSummary.CheckState?
    public var checks: [Check]
    /// The viewer's own unsubmitted review, which collects new comments until it's submitted.
    public var pendingReviewID: String?
    public var pendingCommentCount: Int
    /// Set when the pull request has more files than the first page of 100; `remainingFiles` reads the rest.
    public var nextFilesCursor: String? = nil
    /// The viewer's latest review, and the commit it reviewed: what "Since my review" compares with (M9).
    public var viewerLatestReview: PullRequestSummary.ViewerReview? = nil
    /// Whether the viewer can commit review suggestions to the pull request's branch (M9).
    public var viewerCanApplySuggestion = false
    /// The repository holding the branch, `owner/name`: a fork's for a fork's pull request. Nil once the fork is deleted.
    public var headRepository: String? = nil
}

extension PullRequestDetail {
    /// Merging needs write access to the base repository.
    public var viewerCanMerge: Bool {
        ["ADMIN", "MAINTAIN", "WRITE"].contains(viewerPermission ?? "")
    }

    /// GitHub refuses a merge with conflicts, and a blocked one unless the viewer is an admin.
    public var canMergeNow: Bool {
        switch mergeStateStatus {
        case "DIRTY": false
        case "BLOCKED": viewerCanMergeAsAdmin
        default: true
        }
    }
}

extension GitHubClient {
    /// `repository` is `owner/name`.
    public func pullRequest(repository: String, number: Int) async throws -> PullRequestDetail {
        let parts = repository.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else {
            throw GitHubError.decoding("expected owner/name, got \(repository)")
        }
        let variables: [String: GraphQLValue] = ["owner": .string(parts[0]), "name": .string(parts[1]), "number": .int(number)]
        let document = PullRequestQuery.document(copilotReview: await hasCopilotReviewFields())
        let response = try await graphQL(document, variables: variables, as: PullRequestQuery.Data.self)
        guard let pullRequest = response.data.repository?.pullRequest else {
            throw GitHubError.graphQL(response.errors.isEmpty ? [GraphQLError(message: "Pull request \(repository)#\(number) wasn't found.")] : response.errors)
        }
        return pullRequest.detail(repository: repository)
    }

    /// The files after `cursor` (`PullRequestDetail.nextFilesCursor`), with their viewed marks: 100 a page, up to
    /// GitHub's 3,000. Each page costs 1 point and took about 0.6 s on a 571-file pull request, so the detail shows
    /// first and these follow.
    public func remainingFiles(repository: String, number: Int, after cursor: String) async throws -> [PullRequestDetail.File] {
        let parts = repository.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else {
            throw GitHubError.decoding("expected owner/name, got \(repository)")
        }
        var files: [PullRequestDetail.File] = []
        var next: String? = cursor
        while let after = next, files.count + 100 < PullRequestQuery.fileLimit {
            let variables: [String: GraphQLValue] = ["owner": .string(parts[0]), "name": .string(parts[1]), "number": .int(number), "after": .string(after)]
            let page = try await graphQL(PullRequestQuery.filesPage, variables: variables, as: PullRequestQuery.FilesPageData.self)
            guard let nodes = page.data.repository?.pullRequest?.files, !nodes.items.isEmpty else { break }
            files += nodes.items.map(PullRequestQuery.PullRequest.file)
            next = nodes.pageInfo.flatMap { $0.hasNextPage ? $0.endCursor : nil }
        }
        return files
    }
}

enum PullRequestQuery {
    static func document(copilotReview: Bool) -> String {
        template.replacingOccurrences(of: "COPILOT_FIELDS", with: copilotReview ? " isCopilotCodeReview copilotCodeReviewSeverity" : "")
    }

    private static let template = """
    query PullRequestDetail($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) {
          id number title url state isDraft createdAt updatedAt
          author { login avatarUrl(size: 64) }
          baseRefName headRefName headRefOid headRepository { nameWithOwner } viewerCanApplySuggestion
          mergeable mergeStateStatus reviewDecision viewerDidAuthor viewerCanUpdate viewerCanEnableAutoMerge viewerCanDisableAutoMerge viewerCanMergeAsAdmin
          autoMergeRequest { enabledAt }
          repository { mergeCommitAllowed squashMergeAllowed rebaseMergeAllowed autoMergeAllowed viewerDefaultMergeMethod viewerPermission }
          additions deletions changedFiles
          bodyHTML bodyText
          reviewRequests(first: 20) { nodes { requestedReviewer { __typename ... on User { login } ... on Team { name } ... on Bot { login } ... on Mannequin { login } } } }
          latestReviews(first: 20) { nodes { author { login } state submittedAt } }
          viewerLatestReview { state submittedAt commit { oid } }
          files(first: 100) { totalCount pageInfo { hasNextPage endCursor } nodes { path additions deletions changeType viewerViewedState } }
          reviewThreads(first: 100) {
            totalCount
            nodes {
              id isResolved isOutdated path line startLine diffSide startDiffSide viewerCanResolve viewerCanReply
              comments(first: 50) { nodes { id author { __typename login avatarUrl(size: 48) } body bodyHTML createdAt isMinimizedCOPILOT_FIELDS } }
            }
          }
          reviews(states: PENDING, first: 1) { nodes { id comments { totalCount } } }
          statusCheckRollup {
            state
            contexts(first: 100) {
              nodes {
                __typename
                ... on CheckRun { name status conclusion detailsUrl databaseId checkSuite { app { slug } workflowRun { databaseId } } }
                ... on StatusContext { context state targetUrl }
              }
            }
          }
        }
      }
      rateLimit { cost remaining }
    }
    """

    /// The files after the first 100, a page at a time, for their viewed marks.
    static let filesPage = """
    query PullRequestFilesPage($owner: String!, $name: String!, $number: Int!, $after: String!) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) {
          files(first: 100, after: $after) { pageInfo { hasNextPage endCursor } nodes { path additions deletions changeType viewerViewedState } }
        }
      }
      rateLimit { cost remaining }
    }
    """

    /// GitHub lists at most 3,000 files of a pull request.
    static let fileLimit = 3_000

    struct Data: Decodable, Sendable {
        struct Repository: Decodable, Sendable { var pullRequest: PullRequest? }
        var repository: Repository?
    }

    struct FilesPageData: Decodable, Sendable {
        struct PullRequest: Decodable, Sendable { var files: Nodes<PullRequestQuery.PullRequest.File>? }
        struct Repository: Decodable, Sendable { var pullRequest: PullRequest? }
        var repository: Repository?
    }

    struct PageInfo: Decodable, Sendable {
        var hasNextPage: Bool
        var endCursor: String?
    }

    struct Nodes<Node: Decodable & Sendable>: Decodable, Sendable {
        var totalCount: Int?
        var pageInfo: PageInfo?
        var nodes: [Node?]
        var items: [Node] { nodes.compactMap { $0 } }
    }

    struct Actor: Decodable, Sendable {
        var __typename: String?
        var login: String
        var avatarUrl: URL?
    }

    struct PullRequest: Decodable, Sendable {
        struct Reviewer: Decodable, Sendable {
            struct Requested: Decodable, Sendable { var login: String?; var name: String? }
            var requestedReviewer: Requested?
        }
        struct Review: Decodable, Sendable { var author: Actor?; var state: String; var submittedAt: Date? }
        struct File: Decodable, Sendable { var path: String; var additions: Int; var deletions: Int; var changeType: String; var viewerViewedState: String }
        struct Comment: Decodable, Sendable {
            var id: String
            var author: Actor?
            var body: String
            var bodyHTML: String
            var createdAt: Date
            var isCopilotCodeReview: Bool?
            var copilotCodeReviewSeverity: String?
            var isMinimized: Bool?
        }
        struct Thread: Decodable, Sendable {
            var id: String
            var isResolved: Bool
            var isOutdated: Bool
            var path: String
            var line: Int?
            var startLine: Int?
            var diffSide: String?
            var startDiffSide: String?
            var viewerCanResolve: Bool
            var viewerCanReply: Bool
            var comments: Nodes<Comment>
        }
        /// A `CheckRun` or a `StatusContext`, told apart by `__typename`.
        struct Context: Decodable, Sendable {
            var __typename: String
            var name: String?
            var status: String?
            var conclusion: String?
            var detailsUrl: URL?
            var databaseId: Int?
            var checkSuite: CheckSuite?
            var context: String?
            var state: String?
            var targetUrl: URL?
        }
        struct CheckSuite: Decodable, Sendable {
            struct App: Decodable, Sendable { var slug: String? }
            struct Run: Decodable, Sendable { var databaseId: Int? }
            var app: App?
            var workflowRun: Run?
        }
        struct Rollup: Decodable, Sendable { var state: String; var contexts: Nodes<Context> }
        struct PendingReview: Decodable, Sendable {
            struct Count: Decodable, Sendable { var totalCount: Int }
            var id: String
            var comments: Count
        }

        var id: String
        var number: Int
        var title: String
        var url: URL
        var state: String
        var isDraft: Bool
        var createdAt: Date
        var updatedAt: Date
        var author: Actor?
        var baseRefName: String
        var headRefName: String
        var headRefOid: String
        struct RepositorySettings: Decodable, Sendable {
            var mergeCommitAllowed: Bool
            var squashMergeAllowed: Bool
            var rebaseMergeAllowed: Bool
            var autoMergeAllowed: Bool
            var viewerDefaultMergeMethod: String?
            var viewerPermission: String?
        }
        struct AutoMerge: Decodable, Sendable { var enabledAt: Date? }
        struct HeadRepository: Decodable, Sendable { var nameWithOwner: String }

        var mergeable: String
        var mergeStateStatus: String?
        var reviewDecision: String?
        var viewerDidAuthor: Bool
        var viewerCanUpdate: Bool?
        var viewerCanEnableAutoMerge: Bool?
        var viewerCanDisableAutoMerge: Bool?
        var viewerCanMergeAsAdmin: Bool?
        var autoMergeRequest: AutoMerge?
        var repository: RepositorySettings?
        var additions: Int
        var deletions: Int
        var changedFiles: Int
        var bodyHTML: String
        var bodyText: String?
        var reviewRequests: Nodes<Reviewer>
        var latestReviews: Nodes<Review>
        var viewerLatestReview: InboxQuery.Node.Review?
        var viewerCanApplySuggestion: Bool?
        var headRepository: HeadRepository?
        var files: Nodes<File>?
        var reviewThreads: Nodes<Thread>
        var reviews: Nodes<PendingReview>?
        var statusCheckRollup: Rollup?

        func detail(repository: String) -> PullRequestDetail {
            let files = files?.items ?? []
            return PullRequestDetail(
                id: id, number: number, title: title, url: url, repository: repository,
                state: PullRequestDetail.State(rawValue: state) ?? .open, isDraft: isDraft,
                viewerDidAuthor: viewerDidAuthor, author: author?.login, authorAvatarURL: author?.avatarUrl, createdAt: createdAt, updatedAt: updatedAt,
                baseRef: baseRefName, headRef: headRefName, headOid: headRefOid,
                mergeable: PullRequestDetail.Mergeable(rawValue: mergeable) ?? .unknown,
                mergeStateStatus: mergeStateStatus ?? "UNKNOWN",
                allowedMergeMethods: [
                    self.repository?.mergeCommitAllowed == true ? PullRequestDetail.MergeMethod.merge : nil,
                    self.repository?.squashMergeAllowed == true ? .squash : nil,
                    self.repository?.rebaseMergeAllowed == true ? .rebase : nil,
                ].compactMap { $0 },
                defaultMergeMethod: self.repository?.viewerDefaultMergeMethod.flatMap(PullRequestDetail.MergeMethod.init(rawValue:)),
                autoMergeAllowed: self.repository?.autoMergeAllowed ?? false,
                autoMergeEnabled: autoMergeRequest != nil,
                viewerCanEnableAutoMerge: viewerCanEnableAutoMerge ?? false,
                viewerCanDisableAutoMerge: viewerCanDisableAutoMerge ?? false,
                viewerCanUpdate: viewerCanUpdate ?? false,
                viewerPermission: self.repository?.viewerPermission,
                viewerCanMergeAsAdmin: viewerCanMergeAsAdmin ?? false,
                reviewDecision: reviewDecision.flatMap(PullRequestSummary.ReviewDecision.init(rawValue:)),
                additions: additions, deletions: deletions, changedFiles: changedFiles, bodyHTML: bodyHTML, bodyText: bodyText ?? "",
                requestedReviewers: reviewRequests.items.compactMap { $0.requestedReviewer.flatMap { $0.login ?? $0.name } },
                latestReviews: latestReviews.items.map { .init(author: $0.author?.login, state: $0.state, submittedAt: $0.submittedAt) },
                files: files.map(Self.file),
                fileCount: self.files?.totalCount ?? files.count,
                threads: reviewThreads.items.map { thread in
                    .init(
                        id: thread.id, path: thread.path, line: thread.line, startLine: thread.startLine,
                        side: thread.diffSide ?? "RIGHT", isResolved: thread.isResolved, isOutdated: thread.isOutdated,
                        viewerCanResolve: thread.viewerCanResolve, viewerCanReply: thread.viewerCanReply,
                        comments: thread.comments.items.map {
                            .init(
                                id: $0.id, author: $0.author?.login, authorAvatarURL: $0.author?.avatarUrl, body: $0.body, bodyHTML: $0.bodyHTML,
                                createdAt: $0.createdAt, authorIsBot: $0.author?.__typename == "Bot", isCopilotReview: $0.isCopilotCodeReview ?? false,
                                copilotSeverity: $0.copilotCodeReviewSeverity.flatMap(PullRequestDetail.CopilotSeverity.init(rawValue:)),
                                isMinimized: $0.isMinimized ?? false
                            )
                        },
                        startSide: thread.startDiffSide
                    )
                },
                threadCount: reviewThreads.totalCount ?? reviewThreads.items.count,
                checkState: statusCheckRollup.flatMap { PullRequestSummary.CheckState(rawValue: $0.state) },
                checks: (statusCheckRollup?.contexts.items ?? []).enumerated().map { index, context in
                    Self.check(context, index: index)
                },
                pendingReviewID: reviews?.items.first?.id,
                pendingCommentCount: reviews?.items.first?.comments.totalCount ?? 0,
                nextFilesCursor: self.files?.pageInfo.flatMap { $0.hasNextPage ? $0.endCursor : nil },
                viewerLatestReview: viewerLatestReview.map {
                    PullRequestSummary.ViewerReview(state: $0.state, submittedAt: $0.submittedAt, commit: $0.commit?.oid)
                },
                viewerCanApplySuggestion: viewerCanApplySuggestion ?? false,
                headRepository: headRepository?.nameWithOwner
            )
        }

        static func file(_ file: File) -> PullRequestDetail.File {
            .init(path: file.path, additions: file.additions, deletions: file.deletions, changeType: file.changeType, isViewed: file.viewerViewedState == "VIEWED")
        }

        static func check(_ context: Context, index: Int) -> PullRequestDetail.Check {
            if context.__typename == "CheckRun" {
                let outcome: PullRequestDetail.Check.Outcome = switch (context.status, context.conclusion) {
                case ("COMPLETED", "SUCCESS"): .success
                case ("COMPLETED", "NEUTRAL"): .neutral
                case ("COMPLETED", "SKIPPED"), ("COMPLETED", "STALE"): .skipped
                case ("COMPLETED", _): .failure
                default: .pending
                }
                // Only an Actions job's check run ID is a job ID with a log.
                let isActionsJob = context.checkSuite?.app?.slug == "github-actions"
                return .init(
                    id: "\(index)", name: context.name ?? "Check", outcome: outcome, url: context.detailsUrl,
                    jobID: isActionsJob ? context.databaseId : nil,
                    workflowRunID: isActionsJob ? context.checkSuite?.workflowRun?.databaseId : nil
                )
            }
            let outcome: PullRequestDetail.Check.Outcome = switch context.state {
            case "SUCCESS": .success
            case "FAILURE", "ERROR": .failure
            default: .pending
            }
            return .init(id: "\(index)", name: context.context ?? "Status", outcome: outcome, url: context.targetUrl, jobID: nil)
        }
    }
}
