import Foundation
import GitEngine
import GitHubAPI
import Observation

/// A local branch whose pull request was merged or closed (M8), and whether it can go.
public struct CleanupBranch: Sendable, Equatable, Identifiable {
    public enum Verdict: Sendable, Equatable {
        case deletable
        /// HEAD's branch.
        case current
        /// Checked out in another worktree, at this path.
        case checkedOut(String)
        /// Its tip has commits the pull request's last commit doesn't.
        case hasNewerCommits
        /// The pull request's last commit isn't in this clone, so the branch can't be checked against it.
        case unknownLastCommit
    }

    public var name: String
    public var commit: String
    public var pullRequest: BranchPullRequest
    public var verdict: Verdict
    /// GitHub still has a branch of that name, as a long-lived branch such as `develop` does after each release, so
    /// it isn't ticked for deletion at first.
    public var isOnGitHub: Bool

    public init(name: String, commit: String, pullRequest: BranchPullRequest, verdict: Verdict, isOnGitHub: Bool = false) {
        self.name = name
        self.commit = commit
        self.pullRequest = pullRequest
        self.verdict = verdict
        self.isOnGitHub = isOnGitHub
    }

    public var id: String { name }
}

/// A branch deleted by the clean-up, with the commit it had, to make it again.
public struct DeletedBranch: Sendable, Equatable, Identifiable {
    public var name: String
    public var commit: String

    public init(name: String, commit: String) {
        self.name = name
        self.commit = commit
    }

    public var id: String { name }
    /// `git branch <name> <commit>`.
    public var restoreCommand: String { Git.commandLine(Git.restoreBranchArguments(name, at: commit)) }
}

/// Branch clean-up (M8): the local branches whose pull request was merged or closed, judged by the pull request
/// rather than by git's ancestry, which a squash merge breaks. One action deletes those that can go, after the user
/// confirms the command.
@MainActor
@Observable
public final class BranchCleanupStore {
    public enum State: Equatable, Sendable {
        case looking
        case ready([CleanupBranch])
        case deleting
        /// The branches deleted; those left alone, because they moved or were checked out after they were listed, or
        /// git refused them; and git's message when it refused some.
        case done(deleted: [DeletedBranch], left: [String], problem: String?)
        case failed(String)
    }

    public private(set) var state: State = .looking
    /// The deletable branches ticked for deletion.
    public var chosen: Set<String> = []

    @ObservationIgnored private let repository: Repository
    @ObservationIgnored private let git: Git
    @ObservationIgnored private let gitHub: GitHubRepository
    @ObservationIgnored private let lookUp: BranchPullRequestLookup
    /// A local branch's name on GitHub, its upstream's when it has one.
    @ObservationIgnored private let gitHubName: @MainActor (String) -> String?

    public init(repository: Repository, git: Git, gitHub: GitHubRepository, lookUp: @escaping BranchPullRequestLookup,
                gitHubName: @escaping @MainActor (String) -> String?) {
        self.repository = repository
        self.git = git
        self.gitHub = gitHub
        self.lookUp = lookUp
        self.gitHubName = gitHubName
    }

    /// The branches deletable now, in the order listed.
    public var deletable: [CleanupBranch] {
        guard case .ready(let branches) = state else { return [] }
        return branches.filter { $0.verdict == .deletable }
    }

    /// The deletable branches ticked, which Delete deletes.
    public var toDelete: [CleanupBranch] {
        deletable.filter { chosen.contains($0.name) }
    }

    /// The command Delete runs, as the confirmation shows it.
    public var deleteCommand: String? {
        let names = toDelete.map(\.name)
        return names.isEmpty ? nil : Git.commandLine(Git.deleteBranchesArguments(names))
    }

    /// Reads the local branches, then their pull requests, 50 a query. A branch is listed only when its pull request
    /// was merged or closed and none is open: the lookup gives the open one first.
    public func load() async {
        state = .looking
        let started = ContinuousClock.now
        do {
            let locals = try await git.branchInfos(in: repository).filter { $0.ref.kind == .branch }
            let names = Dictionary(uniqueKeysWithValues: locals.compactMap { info in gitHubName(info.ref.name).map { (info.ref.name, $0) } })
            let found = try await lookUp(gitHub, Array(Set(names.values)).sorted())
            var branches: [CleanupBranch] = []
            for info in locals {
                guard let name = names[info.ref.name], name != found.defaultBranch, let pullRequest = found.branches[name]?.pullRequest,
                      pullRequest.state == .merged || pullRequest.state == .closed
                else {
                    continue
                }
                branches.append(CleanupBranch(name: info.ref.name, commit: info.commit, pullRequest: pullRequest, verdict: try await verdict(info, pullRequest),
                                              isOnGitHub: found.branches[name]?.isOnGitHub ?? false))
            }
            try Task.checkCancellation()
            chosen = Set(branches.filter { $0.verdict == .deletable && !$0.isOnGitHub }.map(\.name))
            state = .ready(branches)
            log.notice("cleanup: \(branches.count, privacy: .public) branches with a finished pull request, \(branches.count { $0.verdict == .deletable }, privacy: .public) deletable, in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch is CancellationError where Task.isCancelled {
            return
        } catch is CancellationError {
            // The lookup has no client: no gh account is signed in to the host.
            state = .failed("No gh account is signed in to this repository's host. Sign in with gh, then check again in Setup.")
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Never HEAD's branch, one checked out in a worktree, or one with commits its pull request doesn't have.
    private func verdict(_ info: BranchInfo, _ pullRequest: BranchPullRequest) async throws -> CleanupBranch.Verdict {
        if info.ref.isHead {
            return .current
        }
        if let worktree = info.worktree {
            return .checkedOut(worktree)
        }
        guard let head = pullRequest.head, let isAncestor = try await git.isAncestor(info.commit, of: head, in: repository) else {
            return .unknownLastCommit
        }
        return isAncestor ? .deletable : .hasNewerCommits
    }

    /// Deletes the ticked branches. The branches are read again first, and one that moved or was checked out since
    /// it was listed is left alone. Git deletes the others even when it refuses one, such as a branch being rebased in
    /// a worktree, so after a refusal the branches are read once more to say which went.
    public func delete() async {
        let wanted = toDelete
        guard !wanted.isEmpty else { return }
        state = .deleting
        do {
            let now = try await localBranches()
            let still = wanted.filter { branch in
                guard let info = now[branch.name] else { return false }
                return info.commit == branch.commit && !info.ref.isHead && info.worktree == nil
            }
            var left = wanted.filter { branch in !still.contains(where: { $0.name == branch.name }) }.map(\.name)
            var deleted = still
            var problem: String?
            do {
                try await git.deleteBranches(still.map(\.name), in: repository)
            } catch {
                problem = error.localizedDescription
                let after = try await localBranches()
                deleted = still.filter { after[$0.name] == nil }
                left += still.filter { after[$0.name] != nil }.map(\.name)
            }
            state = .done(deleted: deleted.map { DeletedBranch(name: $0.name, commit: $0.commit) }, left: left, problem: problem)
            log.notice("cleanup: deleted \(deleted.count, privacy: .public) branches, left \(left.count, privacy: .public)")
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func localBranches() async throws -> [String: BranchInfo] {
        Dictionary(try await git.branchInfos(in: repository).filter { $0.ref.kind == .branch }.map { ($0.ref.name, $0) }) { first, _ in first }
    }
}

extension RepositoryStore {
    /// A store for branch clean-up, when the repository is on GitHub and pull requests can be looked up.
    public func branchCleanupStore() -> BranchCleanupStore? {
        guard let info, let gitHub = info.gitHub, let lookUpBranchPullRequests else { return nil }
        return BranchCleanupStore(repository: info.repository, git: git, gitHub: gitHub, lookUp: lookUpBranchPullRequests) { [weak self] name in
            self?.gitHubName(ofLocal: name, requiresUpstream: false)
        }
    }
}
