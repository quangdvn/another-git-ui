import Foundation
import GitEngine
import GitHubAPI
import Observation

/// Finds the pull request behind each commit on the repository's GitHub host, if an account is signed in there.
public typealias PullRequestLookup = @Sendable (GitHubRepository, [String]) async throws -> [String: CommitPullRequest]

/// A file's blame at a revision: its lines at once, then who last changed each line as git finds out, each commit's age,
/// and the pull requests behind the commits.
@MainActor
@Observable
public final class BlameStore {
    public let path: String
    public let revision: String
    public let repository: Repository
    public let gitHub: GitHubRepository?
    public private(set) var lines: [String] = []
    /// The run that last changed each line, by index from 0; nil until git reaches it.
    public private(set) var owners: [BlameRun?] = []
    /// From 1 (oldest) to 10 (newest), by commit ID.
    public private(set) var ages: [String: Int] = [:]
    public private(set) var pullRequests: [String: CommitPullRequest] = [:]
    public private(set) var isBlaming = false
    public private(set) var error: String?

    @ObservationIgnored private let git: Git
    @ObservationIgnored private let lookUpPullRequests: PullRequestLookup?

    public init(path: String, revision: String, repository: Repository, gitHub: GitHubRepository?, git: Git, lookUpPullRequests: PullRequestLookup?) {
        self.path = path
        self.revision = revision
        self.repository = repository
        self.gitHub = gitHub
        self.git = git
        self.lookUpPullRequests = lookUpPullRequests
    }

    public func load() async {
        let started = ContinuousClock.now
        do {
            lines = try await git.lines(of: path, at: revision, in: repository)
            owners = Array(repeating: nil, count: lines.count)
            isBlaming = true
            defer { isBlaming = false }
            var commits: [String: BlameCommit] = [:]
            var pending: [BlameRun] = []
            var published = ContinuousClock.now
            for try await run in git.blame(path, at: revision, in: repository) {
                commits[run.commit.id] = run.commit
                pending.append(run)
                // A few updates a second, not one per run.
                if ContinuousClock.now - published > .milliseconds(100) {
                    apply(pending)
                    pending.removeAll()
                    published = .now
                }
            }
            apply(pending)
            ages = Git.ageLevels(Array(commits.values))
            log.notice("blame: lines=\(self.lines.count, privacy: .public) commits=\(commits.count, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
            if let gitHub, let lookUpPullRequests {
                do {
                    pullRequests = try await lookUpPullRequests(gitHub, Array(commits.keys))
                    log.notice("blame: pull requests for \(self.pullRequests.count, privacy: .public) of \(commits.count, privacy: .public) commits")
                } catch {
                    log.error("blame: pull requests failed: \(String(describing: error), privacy: .private)")
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func apply(_ runs: [BlameRun]) {
        guard !runs.isEmpty else { return }
        var owners = self.owners
        for run in runs {
            for line in run.lines where line >= 1 && line <= owners.count {
                owners[line - 1] = run
            }
        }
        self.owners = owners
    }
}

extension RepositoryStore {
    public func blameStore(path: String, revision: String) -> BlameStore {
        BlameStore(path: path, revision: revision, repository: info?.repository ?? repository, gitHub: info?.gitHub, git: git, lookUpPullRequests: lookUpPullRequests)
    }
}
