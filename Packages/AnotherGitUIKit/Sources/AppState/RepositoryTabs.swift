import Foundation
import GitEngine
import GitHubAPI

/// Looks up tags' releases on a GitHub repository (M8).
public typealias ReleasesLookup = @Sendable (GitHubRepository, [String]) async throws -> [String: ReleaseSummary]

/// Looks up who GitHub says wrote each of many commits of a repository (M8's Contributors).
public typealias CommitAuthorsLookup = @Sendable (GitHubRepository, [String]) async throws -> [String: CommitAuthor]

/// The tabs of a repository's page (M8), each read only when first opened.
public enum RepositoryTab: String, CaseIterable, Sendable, Identifiable {
    case history, branches, tags, stashes, worktrees, contributors, timeline

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .history: "History"
        case .branches: "Branches"
        case .tags: "Tags"
        case .stashes: "Stashes"
        case .worktrees: "Worktrees"
        case .contributors: "Contributors"
        case .timeline: "Timeline"
        }
    }
}

extension RepositoryStore {
    /// Reads the shown tab's list, the first time it's shown. The view calls it again after each load: Contributors,
    /// which walks the whole history, is counted again there, once HEAD has moved, rather than in every load.
    public func loadTab() async {
        switch tab {
        case .history: break
        case .branches where branchInfos == nil: await readBranchInfos()
        case .tags where tagList == nil: await readTags()
        case .stashes where stashList == nil: await readStashes()
        case .worktrees where worktreeList == nil: await readWorktrees()
        case .contributors:
            guard let info else { return }
            let head = try? await git.commit(for: .head, in: info)
            if contributorList == nil || head != contributorsHead {
                await readContributors(at: head)
            }
        case .timeline:
            guard let info else { return }
            let head = try? await git.commit(for: .head, in: info)
            if timeline == nil || head != timelineHead {
                await readTimeline(at: head)
            }
        default: break
        }
    }

    /// The Timeline tab's commits: the newest 2,000, which git/git reads with their sizes in about 1.2 s; its whole
    /// history takes 36 s (2026-12-03).
    public static let timelineLimit = 2_000

    /// After a reload, reads again the lists already read, so a branch made in a terminal shows up. Pictures GitHub
    /// couldn't give, not having the commit, are asked for again: a push may have brought it.
    func refreshTabs() async {
        let unknown = avatarsUnknown
        avatarsUnknown = [:]
        for (id, contributor) in unknown {
            contributorAvatars.removeValue(forKey: id)
            contributorAppeared(contributor)
        }
        if branchInfos != nil {
            await readBranchInfos()
        }
        if tagList != nil {
            await readTags()
        }
        if stashList != nil {
            await readStashes()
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

    private func readStashes() async {
        let git = git
        if let read = await read(.stashes, { try await git.stashes(in: $0) }) {
            stashList = read
        }
    }

    private func readContributors(at head: String?) async {
        let git = git
        if let read = await read(.contributors, { try await git.contributors(in: $0) }) {
            contributorList = read
            contributorsHead = head
        }
    }

    private func readTimeline(at head: String?) async {
        let git = git
        let limit = Self.timelineLimit
        if let read = await read(.timeline, count: { $0.commits.count }, { try await git.timeline($0, limit: limit) }) {
            timeline = read.commits
            timelineIsTruncated = read.isTruncated
            timelineHead = head
        }
    }

    private func read<Item: Sendable>(_ tab: RepositoryTab, _ read: @Sendable (Repository) async throws -> [Item]) async -> [Item]? {
        await self.read(tab, count: { $0.count }, read)
    }

    /// A tab's list, or nil when it couldn't be read, with why in `tabProblems`. A read stopped because the tab was
    /// left isn't a problem: the list is read again when the tab is next shown.
    private func read<Value: Sendable>(_ tab: RepositoryTab, count: (Value) -> Int, _ read: @Sendable (Repository) async throws -> Value) async -> Value? {
        guard let info else { return nil }
        let started = ContinuousClock.now
        do {
            let items = try await read(info.repository)
            tabProblems[tab] = nil
            let total = count(items)
            log.notice("tabs: \(total, privacy: .public) \(tab.rawValue, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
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

    /// A contributor's row came into view: their picture is looked up by their newest commit, with the others asked
    /// for about then (30 ms), 50 a query. A picture CR-17 already found for their email is used as it is. Answers stay
    /// here: they're for the mapped email, while CR-17 keys its pictures by the email a commit was written with.
    public func contributorAppeared(_ contributor: Contributor) {
        let email = contributor.id
        guard lookUpCommitAuthors != nil, info?.gitHub != nil, contributorAvatars.index(forKey: email) == nil, avatarsWanted[email] == nil else { return }
        if let known = authorAvatars[email] {
            contributorAvatars[email] = known
            return
        }
        avatarsWanted[email] = contributor
        guard avatarLooking == nil else { return }
        avatarLooking = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            await self?.readContributorAvatars()
        }
    }

    /// Looks up the pictures asked for together. One whose newest commit GitHub doesn't have, such as an unpushed one,
    /// gets BF-20's: their newest commit on the GitHub remote.
    private func readContributorAvatars() async {
        defer { avatarLooking = nil }
        while !avatarsWanted.isEmpty, let gitHub = info?.gitHub, let lookUpCommitAuthors {
            let wanted = avatarsWanted
            avatarsWanted = [:]
            let started = ContinuousClock.now
            do {
                let found = try await lookUpCommitAuthors(gitHub, wanted.values.map(\.newestCommit))
                var unknown: [Contributor] = []
                for (email, contributor) in wanted {
                    switch found[contributor.newestCommit] {
                    case .user(let url): contributorAvatars[email] = url
                    case .noUser: contributorAvatars[email] = .some(nil)
                    case .unknownCommit, nil: unknown.append(contributor)
                    }
                }
                for contributor in unknown {
                    switch await pushedCommitAuthor(email: contributor.email, besides: contributor.newestCommit) {
                    case .user(let url): contributorAvatars[contributor.id] = url
                    case .noUser: contributorAvatars[contributor.id] = .some(nil)
                    case .unknownCommit, nil:
                        contributorAvatars[contributor.id] = .some(nil)
                        avatarsUnknown[contributor.id] = contributor
                    }
                }
                log.notice("tabs: looked up \(wanted.count, privacy: .public) contributors' pictures, \(unknown.count, privacy: .public) by a pushed commit, in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
            } catch {
                log.error("tabs: contributor lookup failed: \(String(describing: error), privacy: .private)")
            }
        }
    }

    /// The History tab, searching for the contributor's commits by their email, which `.mailmap` maps (step 1's
    /// `author:`). The email goes in angle brackets, as git writes it, so `ed@…` doesn't match `fred@…` too.
    public func showCommits(by contributor: Contributor) {
        tab = .history
        search.text = HistoryQuery(authors: ["<\(contributor.email)>"]).text
        search.submit()
    }
}
