import Foundation
import GitEngine
import GitHubAPI

/// Looks up branches of a GitHub repository by their names there (CR-13).
public typealias BranchPullRequestLookup = @Sendable (GitHubRepository, [String]) async throws -> BranchPullRequests

/// What the repository shows for a branch's pull request (CR-13).
public enum BranchPullRequestStatus: Sendable, Equatable {
    case pullRequest(BranchPullRequest)
    /// On GitHub without a pull request: GitHub's page to open one.
    case create(URL)
    /// Not on GitHub, so it has to be pushed first.
    case notOnGitHub
}

extension RepositoryStore {
    /// The checked-out branch's pull request. Nil shows no chip: the default branch, a detached HEAD, a repository not
    /// on GitHub, or a branch not looked up yet.
    public var headPullRequest: BranchPullRequestStatus? {
        guard case .branch(let branch) = info?.head else { return nil }
        return status(of: gitHubName(ofLocal: branch, requiresUpstream: false))
    }

    /// Looks up the checked-out branch and every branch in the loaded graph, with the repository's account (CR-03). The
    /// answers are kept per branch, so one that fails leaves the last ones in place.
    func refreshBranchPullRequests() async {
        guard let info, let gitHub = info.gitHub, let lookUpBranchPullRequests else { return }
        var names: [String] = []
        if case .branch(let branch) = info.head, let name = gitHubName(ofLocal: branch, requiresUpstream: false) {
            names.append(name)
        }
        names += rows.flatMap(\.commit.refs).compactMap(gitHubName(of:))
        do {
            let found = try await lookUpBranchPullRequests(gitHub, names)
            var known = branchPullRequests ?? BranchPullRequests(defaultBranch: nil, branches: [:])
            known.defaultBranch = found.defaultBranch ?? known.defaultBranch
            known.branches.merge(found.branches) { $1 }
            known.cost = found.cost
            branchPullRequests = known
            log.notice("pull requests: looked up \(found.branches.count, privacy: .public) branches for \(found.cost, privacy: .public) points")
        } catch {
            log.error("pull requests: branch lookup failed: \(String(describing: error), privacy: .private)")
        }
        var refs: [Ref: BranchPullRequestStatus] = [:]
        for ref in rows.flatMap(\.commit.refs) {
            refs[ref] = gitHubName(of: ref).flatMap(status(of:))
        }
        refPullRequests = refs
    }

    /// A branch pill's name on GitHub: a local branch's upstream there, or a branch of the GitHub remote.
    func gitHubName(of ref: Ref) -> String? {
        switch ref.kind {
        case .branch:
            return gitHubName(ofLocal: ref.name, requiresUpstream: true)
        case .remoteBranch:
            guard let remote = info?.gitHubRemote, ref.name.hasPrefix("\(remote)/") else { return nil }
            return String(ref.name.dropFirst(remote.count + 1))
        case .tag, .head:
            return nil
        }
    }

    /// A local branch's name on GitHub: its upstream's, when it tracks a branch of the GitHub remote. Without an
    /// upstream, its own name, unless `requiresUpstream`.
    func gitHubName(ofLocal branch: String, requiresUpstream: Bool) -> String? {
        guard let upstream = branches?.upstreams[branch] else {
            return requiresUpstream ? nil : branch
        }
        guard let remote = info?.gitHubRemote, upstream.hasPrefix("refs/remotes/\(remote)/") else { return nil }
        return String(upstream.dropFirst("refs/remotes/\(remote)/".count))
    }

    /// The default branch shows nothing; otherwise its pull request, else Create when it's on GitHub, else push first.
    func status(of name: String?) -> BranchPullRequestStatus? {
        guard let name, let known = branchPullRequests, let branch = known.branches[name], name != known.defaultBranch else { return nil }
        if let pullRequest = branch.pullRequest {
            return .pullRequest(pullRequest)
        }
        guard branch.isOnGitHub else { return .notOnGitHub }
        guard let base = known.defaultBranch, let url = info?.gitHub?.compareURL(base: base, head: name) else { return nil }
        return .create(url)
    }
}
