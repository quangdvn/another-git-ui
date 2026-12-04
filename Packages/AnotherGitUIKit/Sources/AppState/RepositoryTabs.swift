import Foundation
import GitEngine
import GitHubAPI

/// Looks up tags' releases on a GitHub repository (M8).
public typealias ReleasesLookup = @Sendable (GitHubRepository, [String]) async throws -> [String: ReleaseSummary]

/// The tabs of a repository's page (M8), each read only when first opened.
public enum RepositoryTab: String, CaseIterable, Sendable, Identifiable {
    case history, branches, tags, worktrees

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .history: "History"
        case .branches: "Branches"
        case .tags: "Tags"
        case .worktrees: "Worktrees"
        }
    }
}

extension RepositoryStore {
    /// Reads the shown tab's list, the first time it's shown.
    public func loadTab() async {
        switch tab {
        case .history: break
        case .branches where branchInfos == nil: await readBranchInfos()
        case .tags where tagList == nil: await readTags()
        case .worktrees where worktreeList == nil: await readWorktrees()
        default: break
        }
    }

    /// After a reload, reads again the lists already read, so a branch made in a terminal shows up.
    func refreshTabs() async {
        if branchInfos != nil {
            await readBranchInfos()
        }
        if tagList != nil {
            await readTags()
        }
        if worktreeList != nil {
            await readWorktrees()
        }
    }

    private func readBranchInfos() async {
        let git = git
        if let read = await read(.branches, { try await git.branchInfos(in: $0) }) {
            branchInfos = read
        }
    }

    private func readTags() async {
        let git = git
        if let read = await read(.tags, { try await git.tags(in: $0) }) {
            tagList = read
        }
    }

    private func readWorktrees() async {
        let git = git
        if let read = await read(.worktrees, { try await git.worktrees(in: $0) }) {
            worktreeList = read
        }
    }

    /// A tab's list, or nil when it couldn't be read, with why in `tabProblems`. A read stopped because the tab was
    /// left isn't a problem: the list is read again when the tab is next shown.
    private func read<Item: Sendable>(_ tab: RepositoryTab, _ read: @Sendable (Repository) async throws -> [Item]) async -> [Item]? {
        guard let info else { return nil }
        let started = ContinuousClock.now
        do {
            let items = try await read(info.repository)
            tabProblems[tab] = nil
            log.notice("tabs: \(items.count, privacy: .public) \(tab.rawValue, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
            return items
        } catch is CancellationError {
            return nil
        } catch {
            tabProblems[tab] = error.localizedDescription
            log.error("tabs: \(tab.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    /// What Compare puts a branch's changes against (M8): its open pull request's base, when that isn't the default
    /// branch, on the GitHub remote; else nil, for the default branch.
    public func compareBase(of ref: Ref) -> Ref? {
        guard let pullRequest = pullRequest(of: ref), pullRequest.state == .open || pullRequest.state == .draft,
              let base = pullRequest.base, base != branchPullRequests?.defaultBranch, let remote = info?.gitHubRemote
        else {
            return nil
        }
        return Ref(kind: .remoteBranch, name: "\(remote)/\(base)")
    }

    /// Whether a branch is the one Compare puts others against, so has nothing to compare with.
    public func isCompareDefault(_ ref: Ref) -> Bool {
        ref.kind != .tag && ref.name == defaultBranchName
    }

    /// Whether the app made this worktree, for a pull request.
    public func isPullRequestWorktree(_ worktree: Worktree) -> Bool {
        guard let worktreeRoot else { return false }
        return worktree.path.hasPrefix(Git.resolved(worktreeRoot.path) + "/")
    }

    // MARK: Lookups for the rows in view

    /// A tag row came into view: its release is looked up with the others asked for about then (30 ms), 50 a query.
    /// Each is looked up once while the app runs; one that failed, again when asked.
    public func tagAppeared(_ name: String) {
        guard lookUpReleases != nil, info?.gitHub != nil, releases.index(forKey: name) == nil, !releasesWanted.contains(name) else { return }
        releasesWanted.insert(name)
        guard releasing == nil else { return }
        releasing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            await self?.readReleases()
        }
    }

    private func readReleases() async {
        defer { releasing = nil }
        while !releasesWanted.isEmpty, let gitHub = info?.gitHub, let lookUpReleases {
            let wanted = Array(releasesWanted)
            releasesWanted = []
            let started = ContinuousClock.now
            do {
                let found = try await lookUpReleases(gitHub, wanted)
                for tag in wanted {
                    releases[tag] = .some(found[tag])
                }
                log.notice("tabs: looked up \(wanted.count, privacy: .public) tags' releases, \(found.count, privacy: .public) found, in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
            } catch {
                log.error("tabs: release lookup failed: \(String(describing: error), privacy: .private)")
            }
        }
    }

    /// A branch row came into view: its pull request is looked up with the others asked for about then (30 ms), with
    /// CR-13's lookup, 50 branches a query.
    public func branchAppeared(_ ref: Ref) {
        guard lookUpBranchPullRequests != nil, info?.gitHub != nil, let name = gitHubName(of: ref),
              branchPullRequests?.branches[name] == nil, !branchesWanted.contains(name)
        else {
            return
        }
        branchesWanted.insert(name)
        guard branching == nil else { return }
        branching = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            await self?.readBranchPullRequests()
        }
    }

    private func readBranchPullRequests() async {
        defer { branching = nil }
        while !branchesWanted.isEmpty, let gitHub = info?.gitHub, let lookUpBranchPullRequests {
            let wanted = Array(branchesWanted)
            branchesWanted = []
            do {
                let found = try await lookUpBranchPullRequests(gitHub, wanted)
                var known = branchPullRequests ?? BranchPullRequests(defaultBranch: nil, branches: [:])
                known.defaultBranch = found.defaultBranch ?? known.defaultBranch
                known.branches.merge(found.branches) { $1 }
                branchPullRequests = known
                log.notice("tabs: looked up \(wanted.count, privacy: .public) branches' pull requests, cost \(found.cost, privacy: .public)")
            } catch {
                log.error("tabs: branch lookup failed: \(String(describing: error), privacy: .private)")
            }
        }
    }

    /// A branch row's pull request, once looked up; nil when it has none.
    public func pullRequest(of ref: Ref) -> BranchPullRequest? {
        guard let name = gitHubName(of: ref), case .pullRequest(let pullRequest)? = status(of: name) else { return nil }
        return pullRequest
    }
}
