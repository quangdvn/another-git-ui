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

    /// "Explain", kept with the pull request while the app runs.
    @ObservationIgnored public private(set) lazy var explanation = SummaryStore(makeModel: makeTextModel) { [weak self] in
        guard let self else { throw CancellationError() }
        return try await self.changeToExplain()
    }

    @ObservationIgnored private let client: GitHubClient
    @ObservationIgnored private let makeTextModel: @Sendable () throws -> any TextModel

    public init(summary: PullRequestSummary, client: GitHubClient, makeTextModel: @escaping @Sendable () throws -> any TextModel = { try FoundationTextModel() }) {
        self.summary = summary
        self.client = client
        self.makeTextModel = makeTextModel
    }

    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let started = ContinuousClock.now
        do {
            detail = try await client.pullRequest(repository: summary.repository, number: summary.number)
            errorMessage = nil
            log.notice("pull-request: loaded files=\(self.detail?.fileCount ?? 0, privacy: .public) threads=\(self.detail?.threadCount ?? 0, privacy: .public) checks=\(self.detail?.checks.count ?? 0, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch where Self.isCancellation(error) {
        } catch {
            errorMessage = error.localizedDescription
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

    @discardableResult
    public func merge(_ method: PullRequestDetail.MergeMethod) async -> Bool {
        guard let detail else { return false }
        return await perform("merge \(method.rawValue)") {
            try await client.merge(pullRequestID: detail.id, method: method, headOid: detail.headOid)
        }
    }

    @discardableResult
    public func setAutoMerge(_ enabled: Bool, method: PullRequestDetail.MergeMethod) async -> Bool {
        guard let detail else { return false }
        return await perform(enabled ? "enable auto-merge" : "disable auto-merge") {
            try await client.setAutoMerge(pullRequestID: detail.id, enabled: enabled, method: method)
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
