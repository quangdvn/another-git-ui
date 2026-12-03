import Foundation
import GitEngine
import Observation
import Summaries

/// The uncommitted changes in detail (M7), read-only: what's staged, what isn't, and the untracked files.
@MainActor
@Observable
public final class WorkingChangesStore {
    public let repository: Repository
    /// The checked-out branch; nil on a detached HEAD.
    public let branch: String?
    public private(set) var changes: WorkingChanges?
    public private(set) var error: String?
    /// Counts up with each load, so the diffs are laid out again.
    public private(set) var loads = 0

    /// "Explain" for the uncommitted changes.
    @ObservationIgnored public private(set) lazy var explanation = SummaryStore(makeModel: makeTextModel) { [weak self] in
        guard let self else { throw CancellationError() }
        return try await self.changeToExplain()
    }

    @ObservationIgnored private let git: Git
    @ObservationIgnored private let makeTextModel: @Sendable () throws -> any TextModel
    /// What the latest load reads the diffs of.
    @ObservationIgnored private(set) var status = WorkingStatus()

    public init(repository: Repository, branch: String?, git: Git, makeTextModel: @escaping @Sendable () throws -> any TextModel = { try FoundationTextModel() }) {
        self.repository = repository
        self.branch = branch
        self.git = git
        self.makeTextModel = makeTextModel
    }

    /// "Uncommitted changes on main".
    public var title: String {
        branch.map { "Uncommitted changes on \($0)" } ?? "Uncommitted changes on a detached HEAD"
    }

    /// Reads the diffs of the changes `status` lists. A newer load cancels this one, which then changes nothing.
    public func load(_ status: WorkingStatus) async {
        let started = ContinuousClock.now
        self.status = status
        do {
            let changes = try await git.workingChanges(status, in: repository)
            try Task.checkCancellation()
            self.changes = changes
            error = nil
            loads += 1
            log.notice("working changes: loaded staged=\(changes.staged.count, privacy: .public) unstaged=\(changes.unstaged.count, privacy: .public) untracked=\(changes.untracked.count, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension RepositoryStore {
    /// A store for the uncommitted changes' detail; the view that shows them owns it.
    public func workingChangesStore() -> WorkingChangesStore {
        let branch: String? = if case .branch(let name) = info?.head { name } else { nil }
        return WorkingChangesStore(repository: info?.repository ?? repository, branch: branch, git: git)
    }
}
