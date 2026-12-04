import Foundation
import GitEngine
import Observation
import Summaries

/// One stash's changes (M8): its tracked files against the commit it was made on, and its untracked files.
@MainActor
@Observable
public final class StashStore {
    public let stash: Stash
    public private(set) var changes: StashChanges?
    public private(set) var error: String?

    /// "Explain" for this stash.
    @ObservationIgnored public private(set) lazy var explanation = SummaryStore(makeModel: makeTextModel) { [weak self] in
        guard let self else { throw CancellationError() }
        return try await self.changeToExplain()
    }

    @ObservationIgnored private let repository: Repository
    @ObservationIgnored private let git: Git
    @ObservationIgnored private let makeTextModel: @Sendable () throws -> any TextModel

    public init(stash: Stash, repository: Repository, git: Git, makeTextModel: @escaping @Sendable () throws -> any TextModel = { try FoundationTextModel() }) {
        self.stash = stash
        self.repository = repository
        self.git = git
        self.makeTextModel = makeTextModel
    }

    public func load() async {
        let started = ContinuousClock.now
        do {
            let changes = try await git.changes(of: stash, in: repository)
            self.changes = changes
            error = nil
            log.notice("stash: loaded files=\(changes.files.count, privacy: .public) untracked=\(changes.untracked.count, privacy: .public) tooLarge=\(changes.isPatchTooLarge, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension RepositoryStore {
    /// A store for one stash's changes; the view that shows the stash owns it.
    public func stashStore(for stash: Stash) -> StashStore {
        StashStore(stash: stash, repository: info?.repository ?? repository, git: git)
    }
}
