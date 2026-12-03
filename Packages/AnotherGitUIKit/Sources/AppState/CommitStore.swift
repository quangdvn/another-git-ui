import Foundation
import GitEngine
import GitHubAPI
import Observation
import Summaries

/// Who GitHub says wrote a commit of `repository` (CR-17).
public typealias CommitAuthorLookup = @Sendable (GitHubRepository, String) async throws -> CommitAuthor

/// One commit's detail: its message body, committer and changed files with their diffs.
@MainActor
@Observable
public final class CommitStore {
    public let commit: Commit
    public let repository: Repository
    public private(set) var detail: CommitDetail?
    public private(set) var error: String?
    /// The picture of the GitHub user behind the author's email, once looked up (CR-17).
    public private(set) var authorAvatarURL: URL?

    /// "Explain" for this commit.
    @ObservationIgnored public private(set) lazy var explanation = SummaryStore(makeModel: makeTextModel) { [weak self] in
        guard let self else { throw CancellationError() }
        return try await self.changeToExplain()
    }

    @ObservationIgnored private let git: Git
    @ObservationIgnored private let makeTextModel: @Sendable () throws -> any TextModel
    @ObservationIgnored private let lookUpAuthorAvatar: (@MainActor () async -> URL?)?

    public init(commit: Commit, repository: Repository, git: Git, makeTextModel: @escaping @Sendable () throws -> any TextModel = { try FoundationTextModel() },
                lookUpAuthorAvatar: (@MainActor () async -> URL?)? = nil) {
        self.commit = commit
        self.repository = repository
        self.git = git
        self.makeTextModel = makeTextModel
        self.lookUpAuthorAvatar = lookUpAuthorAvatar
    }

    /// The detail from git, then the author's picture from GitHub, which the header shows once it's there.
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
        if authorAvatarURL == nil, let lookUpAuthorAvatar {
            authorAvatarURL = await lookUpAuthorAvatar()
        }
    }
}

extension RepositoryStore {
    /// A store for one commit's detail; the view that shows the commit owns it.
    public func commitStore(for commit: Commit) -> CommitStore {
        CommitStore(commit: commit, repository: info?.repository ?? repository, git: git, lookUpAuthorAvatar: { [weak self] in
            await self?.authorAvatar(of: commit)
        })
    }
}
