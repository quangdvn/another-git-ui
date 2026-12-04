import Foundation
import GitHubAPI
import Observation
import Summaries

/// One pull request: its detail, its files, and the review actions on it.
/// The inbox row is enough for the header, so it shows at once; the detail loads behind it.
@MainActor
@Observable
public final class PullRequestStore {
    public let summary: PullRequestSummary
    public private(set) var detail: PullRequestDetail?
    public private(set) var errorMessage: String?
    public private(set) var isLoading = false
    /// The changed files with parsed patches, loaded when the Files tab first opens.
    public private(set) var files: [PullRequestFile]?
    public private(set) var filesError: String?
    public private(set) var isLoadingFiles = false
    /// Set when a reply, resolve or viewed change fails; cleared by the next success.
    public private(set) var actionError: String?
    /// True while GitHub merges in the background (`merge-async`), for the sheet's "Merging…".
    public private(set) var isMerging = false
    /// What changed since the viewer's last review, read when first asked for (M9).
    public private(set) var isLoadingSinceReview = false
    /// The changes read, and the reviewed commit and head they're between.
    private var loadedSinceReview: (key: String, changes: ChangesSinceReview)?
    /// Why they couldn't be read, for that reviewed commit and head.
    private var sinceReviewFailure: (key: String, message: String)?
    /// Counts the loads begun, so only the latest one clears `isLoadingSinceReview`.
    @ObservationIgnored private var sinceReviewLoads = 0
    /// What orders the files for review (M9): the head's `.gitattributes`, read once for each head, and the paths of the
    /// repository's most recently updated open pull requests, shared for 10 minutes.
    private var loadedAttributes: (head: String, attributes: GitAttributes?)? {
        didSet { reviewOrderReads += 1 }
    }
    public private(set) var openPullRequests: OpenPullRequestPaths? {
        didSet { reviewOrderReads += 1 }
    }
    private var reviewOrderReads = 0

    /// "Explain", kept with the pull request while the app runs.
    @ObservationIgnored public private(set) lazy var explanation = SummaryStore(makeModel: makeTextModel) { [weak self] in
        guard let self else { throw CancellationError() }
        return try await self.changeToExplain()
    }

    @ObservationIgnored private let client: GitHubClient
    @ObservationIgnored private let makeTextModel: @Sendable () throws -> any TextModel
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let openPullRequestsCache: OpenPullRequestsCache

    /// `openPullRequestsCache` is shared by the app's pull requests; each test's store gets its own.
    public init(
        summary: PullRequestSummary,
        client: GitHubClient,
        makeTextModel: @escaping @Sendable () throws -> any TextModel = { try FoundationTextModel() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        openPullRequestsCache: OpenPullRequestsCache? = nil
    ) {
        self.summary = summary
        self.client = client
        self.makeTextModel = makeTextModel
        self.sleep = sleep
        self.openPullRequestsCache = openPullRequestsCache ?? OpenPullRequestsCache()
    }

    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        let started = ContinuousClock.now
        var more: (cursor: String, firstPage: Int)?
        do {
            var loaded = try await client.pullRequest(repository: summary.repository, number: summary.number)
            if let cursor = loaded.nextFilesCursor {
                more = (cursor, loaded.files.count)
                // A reload after each action would otherwise blank the marks past the first page until they're read again.
                let firstPage = Set(loaded.files.map(\.path))
                loaded.files += (detail?.files ?? []).filter { !firstPage.contains($0.path) }
            }
            detail = loaded
            errorMessage = nil
            log.notice("pull-request: loaded files=\(loaded.fileCount, privacy: .public) threads=\(loaded.threadCount, privacy: .public) checks=\(loaded.checks.count, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch where Self.isCancellation(error) {
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
        if let more {
            await loadRemainingFiles(after: more.cursor, firstPage: more.firstPage)
        }
    }

    /// Reads the viewed marks of the files past the first page of 100, once the detail is showing. On failure, the
    /// files keep the marks they had.
    private func loadRemainingFiles(after cursor: String, firstPage: Int) async {
        let started = ContinuousClock.now
        do {
            let rest = try await client.remainingFiles(repository: summary.repository, number: summary.number, after: cursor)
            guard var current = detail else { return }
            current.files = Array(current.files.prefix(firstPage)) + rest
            detail = current
            log.notice("pull-request: viewed marks for \(rest.count, privacy: .public) more files in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch where Self.isCancellation(error) {
        } catch {
            log.error("pull-request: more files failed: \(String(describing: error), privacy: .private)")
        }
    }

    /// The head's `.gitattributes`, once it's been read for the head now.
    public var gitAttributes: GitAttributes? {
        guard let loaded = loadedAttributes, loaded.head == detail?.headOid else { return nil }
        return loaded.attributes
    }

    /// Changes when what orders the files for review does, for a view to put them in order again.
    public var reviewOrderKey: String {
        "\(detail?.headOid ?? "")|\(reviewOrderReads)"
    }

    /// Reads what orders the files for review: the head's `.gitattributes`, and the paths of the repository's most
    /// recently updated open pull requests. The files are put in order without them, so a failure is only logged.
    public func loadReviewOrder() async {
        guard let head = detail?.headOid else { return }
        let started = ContinuousClock.now
        async let attributes: Void = loadAttributes(head: head)
        async let open: Void = loadOpenPullRequests()
        _ = await (attributes, open)
        log.notice("pull-request: review order attributes=\(self.gitAttributes?.ruleCount ?? 0, privacy: .public) open=\(self.openPullRequests?.byNumber.count ?? 0, privacy: .public) cost=\(self.openPullRequests?.cost ?? 0, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
    }

    private func loadAttributes(head: String) async {
        guard loadedAttributes?.head != head else { return }
        do {
            var attributes: GitAttributes?
            if let text = try await client.gitAttributes(repository: summary.repository, commit: head) {
                attributes = await GitAttributes.read(text)
            }
            // A newer head's may have landed meanwhile.
            guard detail?.headOid == head else { return }
            loadedAttributes = (head, attributes)
        } catch where Self.isCancellation(error) {
        } catch {
            log.error("pull-request: .gitattributes failed: \(String(describing: error), privacy: .private)")
        }
    }

    private func loadOpenPullRequests() async {
        let client = client
        let repository = summary.repository
        do {
            openPullRequests = try await openPullRequestsCache.paths("\(summary.url.host() ?? "")/\(repository)") {
                try await client.openPullRequestPaths(repository: repository)
            }
        } catch where Self.isCancellation(error) {
        } catch {
            log.error("pull-request: open pull requests failed: \(String(describing: error), privacy: .private)")
        }
    }

    /// What changed since the viewer's last review, as of the head now; nil until it's read.
    public var changesSinceReview: ChangesSinceReview? {
        guard let loaded = loadedSinceReview, loaded.key == sinceReviewKey else { return nil }
        return loaded.changes
    }

    public var sinceReviewError: String? {
        guard let failure = sinceReviewFailure, failure.key == sinceReviewKey else { return nil }
        return failure.message
    }

    private var sinceReviewKey: String? {
        guard let reviewed = reviewedCommit, let head = detail?.headOid else { return nil }
        return "\(reviewed)...\(head)"
    }

    /// Reads what changed since the viewer's last review, for the reviewed commit and head now (M9). A load already
    /// running doesn't stop it: it may be for an older head, or cancelled, as when the switch goes off and on.
    public func loadSinceReview() async {
        guard let key = sinceReviewKey, let reviewed = reviewedCommit, let head = detail?.headOid,
              changesSinceReview == nil else { return }
        sinceReviewLoads += 1
        let load = sinceReviewLoads
        isLoadingSinceReview = true
        defer {
            if load == sinceReviewLoads {
                isLoadingSinceReview = false
            }
        }
        let started = ContinuousClock.now
        let client = client
        let repository = summary.repository
        do {
            async let commits = client.pullRequestCommits(repository: repository, number: summary.number)
            async let comparison = client.compare(repository: repository, base: reviewed, head: head)
            let changes = try await ChangesSinceReview.make(reviewed: reviewed, commits: commits, comparison: comparison) { sha in
                try await client.commitFiles(repository: repository, sha: sha)
            }
            guard key == sinceReviewKey else { return }
            loadedSinceReview = (key, changes)
            sinceReviewFailure = nil
            let milliseconds = Int((ContinuousClock.now - started) / .milliseconds(1))
            switch changes {
            case .files(let files, let baseMerged):
                log.notice("pull-request: since review files=\(files.count, privacy: .public) baseMerged=\(baseMerged, privacy: .public) in \(milliseconds, privacy: .public) ms")
            case .unavailable(let reason):
                log.notice("pull-request: since review unavailable \(String(describing: reason), privacy: .public) in \(milliseconds, privacy: .public) ms")
            }
        } catch where Self.isCancellation(error) {
        } catch {
            if key == sinceReviewKey {
                sinceReviewFailure = (key, error.localizedDescription)
            }
        }
    }

    public func loadFiles() async {
        guard !isLoadingFiles else { return }
        isLoadingFiles = true
        defer { isLoadingFiles = false }
        let started = ContinuousClock.now
        do {
            let files = try await client.pullRequestFiles(repository: summary.repository, number: summary.number)
            self.files = files
            filesError = nil
            let lines = files.reduce(0) { $0 + ($1.hunks?.reduce(0) { $0 + $1.lines.count } ?? 0) }
            log.notice("pull-request: files=\(files.count, privacy: .public) diff-lines=\(lines, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch where Self.isCancellation(error) {
        } catch {
            filesError = error.localizedDescription
        }
    }

    /// Returns true when the reply was posted (or added to the pending review).
    @discardableResult
    public func reply(to threadID: String, body: String) async -> Bool {
        await perform("reply") {
            try await client.replyToThread(threadID, body: body, pendingReviewID: detail?.pendingReviewID)
        }
    }

    public func setResolved(_ threadID: String, _ resolved: Bool) async {
        await perform(resolved ? "resolve" : "unresolve") {
            try await client.setThreadResolved(threadID, resolved)
        }
    }

    /// Updates the checkmark at once and puts it back if GitHub refuses.
    public func setViewed(_ path: String, _ viewed: Bool) async {
        guard let pullRequestID = detail?.id, let index = detail?.files.firstIndex(where: { $0.path == path }) else { return }
        detail?.files[index].isViewed = viewed
        do {
            try await client.setFileViewed(pullRequestID: pullRequestID, path: path, viewed)
            actionError = nil
        } catch {
            detail?.files[index].isViewed = !viewed
            actionError = error.localizedDescription
        }
    }

    public func isViewed(_ path: String) -> Bool? {
        detail?.files.first { $0.path == path }?.isViewed
    }

    /// Adds a line comment to the viewer's pending review, starting one if needed.
    @discardableResult
    public func addComment(path: String, line: Int, side: String, body: String) async -> Bool {
        guard let detail else { return false }
        return await perform("comment") {
            let reviewID = if let pending = detail.pendingReviewID {
                pending
            } else {
                try await client.startReview(pullRequestID: detail.id)
            }
            try await client.addReviewComment(reviewID: reviewID, path: path, line: line, side: side, body: body)
        }
    }

    /// Submits the pending review, or posts a one-step review when there are no pending comments.
    @discardableResult
    public func submitReview(_ event: ReviewEvent, body: String) async -> Bool {
        guard let detail else { return false }
        return await perform("submit \(event.rawValue)") {
            try await client.submitReview(pullRequestID: detail.id, pendingReviewID: detail.pendingReviewID, event: event, body: body)
        }
    }

    public func discardReview() async {
        guard let reviewID = detail?.pendingReviewID else { return }
        await perform("discard review") {
            try await client.deleteReview(reviewID: reviewID)
        }
    }

    /// The Actions job log for a check run. Third-party check runs have no log here.
    /// A file's history on GitHub, from the pull request's head back (no local clone needed).
    public func fileHistory(_ path: String, at head: String) async throws -> [RemoteCommit] {
        let (owner, name) = ownerAndName
        return try await client.fileHistory(owner: owner, name: name, revision: head, path: path)
    }

    /// A file's blame on GitHub at the pull request's head, with its text.
    public func blame(_ path: String, at head: String) async throws -> RemoteBlame {
        let (owner, name) = ownerAndName
        let started = ContinuousClock.now
        let blame = try await client.blame(owner: owner, name: name, revision: head, path: path)
        log.notice("pull-request: blame ranges=\(blame.ranges.count, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        return blame
    }

    private var ownerAndName: (String, String) {
        let parts = summary.repository.split(separator: "/", maxSplits: 1).map(String.init)
        return (parts.first ?? "", parts.count > 1 ? parts[1] : "")
    }

    /// The run behind an Actions check, for its graph in the app, with that job selected (CR-20). Nil for checks of
    /// other apps.
    public func workflowRun(for check: PullRequestDetail.Check) -> WorkflowRunStore? {
        guard let runID = check.workflowRunID else { return nil }
        return WorkflowRunStore(repository: summary.repository, runID: runID, selecting: check.jobID, client: client)
    }

    /// An Actions job's state and steps, to follow it while it runs: its log exists only once it's finished (BF-19).
    public func job(for check: PullRequestDetail.Check) async throws -> WorkflowJob {
        guard let jobID = check.jobID else {
            throw GitHubError.http(status: 404, message: "Only GitHub Actions jobs have logs here.")
        }
        return try await client.job(repository: summary.repository, id: jobID)
    }

    public func jobLog(for check: PullRequestDetail.Check) async throws -> String {
        guard let jobID = check.jobID else {
            throw GitHubError.http(status: 404, message: "Only GitHub Actions jobs have logs here.")
        }
        return try await client.jobLog(repository: summary.repository, jobID: jobID)
    }

    /// How many times a pending background merge is checked: every second for 10 s, then every 3 s, about two
    /// minutes in all.
    static let mergeChecks = 50

    /// Merges through `merge-async` and waits for GitHub to finish, or with GraphQL on a server without it.
    /// An admin merging a blocked pull request bypasses the branch's rules, as the sheet warns (BF-04).
    @discardableResult
    public func merge(_ method: PullRequestDetail.MergeMethod) async -> Bool {
        guard let detail else { return false }
        isMerging = true
        defer { isMerging = false }
        return await perform("merge \(method.rawValue)") {
            let bypassRules = detail.mergeStateStatus == "BLOCKED" && detail.viewerCanMergeAsAdmin
            guard var merge = try await client.requestMerge(
                repository: summary.repository, number: summary.number, method: method, headOid: detail.headOid, bypassRules: bypassRules
            ) else {
                log.notice("pull-request: the server has no async merge; merging with GraphQL")
                try await client.merge(pullRequestID: detail.id, method: method, headOid: detail.headOid)
                return
            }
            var checks = 0
            while merge.status == .pending {
                guard let id = merge.id, checks < Self.mergeChecks else {
                    throw GitHubError.stillMerging
                }
                checks += 1
                try await sleep(.seconds(checks <= 10 ? 1 : 3))
                merge = try await client.asyncMerge(repository: summary.repository, number: summary.number, id: id)
            }
            log.notice("pull-request: async merge \(merge.status.rawValue, privacy: .public) after \(checks, privacy: .public) checks")
            if merge.status == .failed {
                throw GitHubError.mergeFailed(merge.message ?? "no reason given.")
            }
        }
    }

    @discardableResult
    public func setAutoMerge(_ enabled: Bool, method: PullRequestDetail.MergeMethod) async -> Bool {
        guard let detail else { return false }
        return await perform(enabled ? "enable auto-merge" : "disable auto-merge") {
            try await client.setAutoMerge(pullRequestID: detail.id, enabled: enabled, method: method)
        }
    }

    /// Commits the chosen suggestions to the pull request's branch in one commit, then resolves their threads, as
    /// github.com does. The commit is refused if the branch moved since the pull request loaded; the detail is then read
    /// again, so the next try commits on the new head.
    @discardableResult
    public func applySuggestions(_ suggestions: [ReviewSuggestion], headline: String) async -> Bool {
        guard let detail, !suggestions.isEmpty else { return false }
        guard let branchRepository = detail.headRepository else {
            actionError = "The pull request's branch is in a repository that no longer exists."
            return false
        }
        let client = client
        let repository = summary.repository
        let paths = Set(suggestions.map(\.path)).sorted()
        return await perform("apply \(suggestions.count) suggestions") {
            let commit: String
            let changed: [String: String]
            do {
                let texts = try await client.fileTexts(repository: repository, commit: detail.headOid, paths: paths)
                changed = try ReviewSuggestion.apply(suggestions, to: texts)
                commit = try await client.createCommit(
                    onBranch: detail.headRef, repository: branchRepository, expectedHeadOid: detail.headOid, headline: headline, files: changed
                )
            } catch GitHubError.graphQL(let errors) where errors.contains(where: { $0.type == "STALE_DATA" }) {
                await load()
                throw ReviewSuggestion.ApplyError.branchMoved(detail.headRef)
            } catch let error as ReviewSuggestion.ApplyError {
                if case .changed = error {
                    await load()
                }
                throw error
            }
            log.notice("pull-request: committed \(suggestions.count, privacy: .public) suggestions to \(changed.count, privacy: .public) files as \(commit.prefix(12), privacy: .public)")
            for threadID in Set(suggestions.filter(\.canResolveThread).map(\.threadID)) {
                do {
                    try await client.setThreadResolved(threadID, true)
                } catch {
                    log.error("pull-request: resolving an applied suggestion's thread failed: \(String(describing: error), privacy: .private)")
                }
            }
        }
    }

    /// Runs a mutation, then reloads the detail so threads show GitHub's state.
    @discardableResult
    private func perform(_ name: String, _ mutation: () async throws -> Void) async -> Bool {
        do {
            try await mutation()
            actionError = nil
            log.notice("pull-request: \(name, privacy: .public) done")
            await load()
            return true
        } catch {
            actionError = error.localizedDescription
            log.error("pull-request: \(name, privacy: .public) failed: \(String(describing: error), privacy: .private)")
            return false
        }
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
