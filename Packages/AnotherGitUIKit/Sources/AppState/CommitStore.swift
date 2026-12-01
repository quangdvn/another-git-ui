import Foundation
import GitEngine
import Observation
import Summaries

/// One commit's detail: its message body, committer and changed files with their diffs.
@MainActor
@Observable
public final class CommitStore {
    public let commit: Commit
    public let repository: Repository
    public private(set) var detail: CommitDetail?
    public private(set) var error: String?

    /// "Explain" for this commit.
    @ObservationIgnored public private(set) lazy var explanation = SummaryStore(makeModel: makeTextModel) { [weak self] in
        guard let self else { throw CancellationError() }
        return try await self.changeToExplain()
    }

    @ObservationIgnored private let git: Git
    @ObservationIgnored private let makeTextModel: @Sendable () throws -> any TextModel

    public init(commit: Commit, repository: Repository, git: Git, makeTextModel: @escaping @Sendable () throws -> any TextModel = { try FoundationTextModel() }) {
        self.commit = commit
        self.repository = repository
        self.git = git
        self.makeTextModel = makeTextModel
    }

    public func load() async {
        let started = ContinuousClock.now
        do {
            let detail = try await git.detail(of: commit, in: repository)
            self.detail = detail
            error = nil
            let lines = detail.files.reduce(0) { $0 + ($1.hunks?.reduce(0) { $0 + $1.lines.count } ?? 0) }
            log.notice("commit: loaded files=\(detail.files.count, privacy: .public) lines=\(lines, privacy: .public) tooLarge=\(detail.isPatchTooLarge, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension RepositoryStore {
    /// A store for one commit's detail; the view that shows the commit owns it.
    public func commitStore(for commit: Commit) -> CommitStore {
        CommitStore(commit: commit, repository: info?.repository ?? repository, git: git)
    }
}
