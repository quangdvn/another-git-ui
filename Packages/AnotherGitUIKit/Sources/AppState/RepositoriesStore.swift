import Foundation
import GitEngine
import GitHubAPI
import Observation

/// The local repositories linked in the app. Only their paths are saved; nothing is written to the repositories.
@MainActor
@Observable
public final class RepositoriesStore {
    public private(set) var repositories: [Repository] = []
    /// Why the last add failed, in words that say what to do.
    public var addError: String?
    /// The sidebar groups the user folded (CR-05).
    public private(set) var collapsedGroups: Set<String>
    /// The pinned repositories' paths, in the order they were pinned (CR-06).
    public private(set) var pinnedPaths: [String]

    @ObservationIgnored private let git: Git
    @ObservationIgnored private let defaults: UserDefaults

    public init(git: Git, defaults: UserDefaults) {
        self.git = git
        self.defaults = defaults
        repositories = (defaults.data(forKey: SettingsKey.repositories)).flatMap { try? JSONDecoder().decode([Repository].self, from: $0) } ?? []
        collapsedGroups = Set(defaults.stringArray(forKey: SettingsKey.collapsedRepositoryGroups) ?? [])
        pinnedPaths = defaults.stringArray(forKey: SettingsKey.pinnedRepositories) ?? []
    }

    /// The pinned repositories, first in the sidebar (CR-06).
    public var pinned: [Repository] {
        pinnedPaths.compactMap { path in repositories.first { $0.path == path } }
    }

    public func isPinned(_ repository: Repository) -> Bool {
        pinnedPaths.contains(repository.path)
    }

    public func setPinned(_ pinned: Bool, _ repository: Repository) {
        guard pinned != isPinned(repository) else { return }
        if pinned {
            pinnedPaths.append(repository.path)
        } else {
            pinnedPaths.removeAll { $0 == repository.path }
        }
        defaults.set(pinnedPaths, forKey: SettingsKey.pinnedRepositories)
    }

    public func isCollapsed(_ group: RepositoryGroup.Kind) -> Bool {
        collapsedGroups.contains(group.storageKey)
    }

    public func setCollapsed(_ collapsed: Bool, _ group: RepositoryGroup.Kind) {
        if collapsed {
            collapsedGroups.insert(group.storageKey)
        } else {
            collapsedGroups.remove(group.storageKey)
        }
        defaults.set(collapsedGroups.sorted(), forKey: SettingsKey.collapsedRepositoryGroups)
    }

    /// Links the repository at or above `url` (once) and returns it, so the caller can select it.
    @discardableResult
    public func add(_ url: URL) async -> Repository? {
        do {
            let repository = try await git.inspect(url).repository
            addError = nil
            if !repositories.contains(repository) {
                repositories.append(repository)
                save()
                log.notice("repositories: added \(repository.isBare ? "a bare repository" : "a repository", privacy: .public), \(self.repositories.count, privacy: .public) linked")
            }
            return repository
        } catch {
            addError = error.localizedDescription
            return nil
        }
    }

    /// Moves `repository` before `anchor` in the saved order, or to the end when there's none (CR-07).
    public func move(_ repository: Repository, before anchor: Repository?) {
        guard repository != anchor, let from = repositories.firstIndex(of: repository) else { return }
        repositories.remove(at: from)
        repositories.insert(repository, at: anchor.flatMap { repositories.firstIndex(of: $0) } ?? repositories.endIndex)
        save()
    }

    /// Pins `repository` at `index` of the pinned list, moving it there if it's pinned already (CR-07).
    public func pin(_ repository: Repository, at index: Int) {
        var paths = pinned.map(\.path)
        let anchor = index < paths.count ? paths[index] : nil
        guard anchor != repository.path else { return }
        paths.removeAll { $0 == repository.path }
        paths.insert(repository.path, at: anchor.flatMap { paths.firstIndex(of: $0) } ?? paths.endIndex)
        pinnedPaths = paths
        defaults.set(pinnedPaths, forKey: SettingsKey.pinnedRepositories)
    }

    /// Unlinks the repository; its files stay as they are.
    public func remove(_ repository: Repository) {
        setPinned(false, repository)
        repositories.removeAll { $0 == repository }
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(repositories), forKey: SettingsKey.repositories)
    }
}

/// A commit and how to draw it in the graph.
public struct HistoryRow: Identifiable, Sendable, Equatable {
    public let commit: Commit
    public let graph: GraphRow

    public init(commit: Commit, graph: GraphRow) {
        self.commit = commit
        self.graph = graph
    }

    public var id: String { commit.id }
}

/// One repository's description and the pages of history loaded so far, laid out as a graph.
@MainActor
@Observable
public final class RepositoryStore {
    public let repository: Repository
    public private(set) var info: RepositoryInfo?
    public private(set) var rows: [HistoryRow] = []
    /// The graph columns the loaded rows need.
    public private(set) var graphColumns = 1
    public private(set) var hasMore = false
    public private(set) var isLoading = false
    public internal(set) var error: String?
    /// The worktrees the app made for this repository's pull requests.
    public internal(set) var worktrees: [Worktree] = []
    /// More than a page of history and no commit-graph: "Optimize…" would make it load much faster.
    public internal(set) var needsCommitGraph = false
    public internal(set) var isOptimizing = false
    /// The branches the header's menu offers (CR-09); nil for a bare repository or until they're read.
    public internal(set) var branches: BranchList?
    public internal(set) var isSwitching = false
    /// Why the last switch didn't happen; the view clears it once it has said so.
    public var switchProblem: BranchSwitchProblem?
    /// What GitHub said about the checked-out branch and the branches in the graph, kept per branch (CR-13).
    public internal(set) var branchPullRequests: BranchPullRequests?
    /// The pull request item of each branch pill in the loaded graph (CR-13).
    public internal(set) var refPullRequests: [Ref: BranchPullRequestStatus] = [:]

    @ObservationIgnored let git: Git
    @ObservationIgnored let lookUpPullRequests: PullRequestLookup?
    @ObservationIgnored let lookUpBranchPullRequests: BranchPullRequestLookup?
    @ObservationIgnored let lookUpCommitAuthor: CommitAuthorLookup?
    /// Each commit author email's picture while the app runs, nil when no GitHub user has the email (CR-17).
    @ObservationIgnored private var authorAvatars: [String: URL?] = [:]
    /// Where the app puts pull request worktrees; nil in tests that don't make any.
    @ObservationIgnored let worktreeRoot: URL?
    @ObservationIgnored var isTreeless = false
    @ObservationIgnored private var layout = GraphLayout()
    /// Whether the repository's view is on screen; a change while it isn't marks the store stale (BF-11).
    @ObservationIgnored private(set) var isShown = false
    @ObservationIgnored private(set) var isStale = false
    @ObservationIgnored private var watching: Task<Void, Never>?

    public init(repository: Repository, git: Git, lookUpPullRequests: PullRequestLookup? = nil, lookUpBranchPullRequests: BranchPullRequestLookup? = nil,
                lookUpCommitAuthor: CommitAuthorLookup? = nil, worktreeRoot: URL? = nil) {
        self.repository = repository
        self.git = git
        self.lookUpPullRequests = lookUpPullRequests
        self.lookUpBranchPullRequests = lookUpBranchPullRequests
        self.lookUpCommitAuthor = lookUpCommitAuthor
        self.worktreeRoot = worktreeRoot
    }

    /// The picture of the GitHub user behind `commit`'s author email (CR-17), asked once per email. A commit GitHub
    /// doesn't have, such as an unpushed one, isn't remembered: another commit by its author can still answer.
    func authorAvatar(of commit: Commit) async -> URL? {
        let email = commit.authorEmail.lowercased()
        if let known = authorAvatars[email] {
            return known
        }
        guard let gitHub = info?.gitHub, let lookUpCommitAuthor else { return nil }
        switch try? await lookUpCommitAuthor(gitHub, commit.id) {
        case .user(let url):
            authorAvatars[email] = url
            return url
        case .noUser:
            authorAvatars[email] = .some(nil)
            return nil
        case .unknownCommit, nil:
            return nil
        }
    }

    /// Describes the repository and loads its history, both at once: only a detached HEAD needs another walk. A reload
    /// keeps as many commits as were loaded, so the selected one stays. A change git makes meanwhile (BF-11) brings one
    /// more load while the view is shown.
    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        repeat {
            isStale = false
            await loadOnce()
        } while isStale && isShown
        startWatching()
    }

    private func loadOnce() async {
        let started = ContinuousClock.now
        let limit = max(Git.pageSize, rows.count)
        do {
            async let inspected = git.inspect(URL(fileURLWithPath: repository.path))
            async let firstPage = git.log(repository, limit: limit)
            let info = try await inspected
            var page = try await firstPage
            if Git.isDetached(info.head) {
                page = try await git.log(info, limit: limit)
            }
            let laidOut = await GraphLayout.add(page, to: GraphLayout())
            self.info = info
            layout = laidOut.layout
            rows = zip(page, laidOut.rows).map(HistoryRow.init)
            graphColumns = laidOut.rows.map(\.width).max() ?? 1
            hasMore = page.count == limit
            error = nil
            let remote = info.gitHub.map { $0.host == "github.com" ? "github.com" : "other" } ?? "none"
            log.notice("repository: loaded format=\(info.objectFormat, privacy: .public) remote=\(remote, privacy: .public) commits=\(page.count, privacy: .public) columns=\(self.graphColumns, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
            // After the first page shows: whether a commit-graph would help, and the pull request worktrees.
            isTreeless = (try? await git.isTreelessClone(info.repository)) ?? false
            let hasGraph = (try? await git.hasCommitGraph(info.repository)) ?? true
            needsCommitGraph = hasMore && !hasGraph
            if needsCommitGraph {
                log.notice("repository: no commit-graph; offering Optimize")
            }
            await refreshWorktrees()
            await refreshBranches()
            await refreshBranchPullRequests()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The view appeared: the first time, or after git changed something while it was away, it loads (BF-11).
    public func appeared() async {
        isShown = true
        if info == nil || isStale {
            await load()
        }
    }

    public func disappeared() {
        isShown = false
    }

    /// Git changed what the view shows (BF-11): it reloads now if the view is shown, else when it next appears.
    func gitChanged() async {
        isStale = true
        guard isShown else {
            log.notice("repository: changed while hidden; reloads when shown")
            return
        }
        guard !isLoading else { return }
        log.notice("repository: changed; reloading")
        await load()
    }

    /// After the first load, reloads whenever git changes HEAD, the refs or the worktrees, in a terminal or anywhere.
    private func startWatching() {
        guard watching == nil, let repository = info?.repository else { return }
        watching = Task { [weak self, git] in
            guard let directories = try? await git.gitDirectories(of: repository), !directories.isEmpty else { return }
            for await _ in RepositoryWatcher.changes(in: directories) {
                guard let self else { return }
                await self.gitChanged()
            }
        }
    }

    isolated deinit {
        watching?.cancel()
    }

    /// The next page, when the list scrolls to its end.
    public func loadMore() async {
        guard hasMore, !isLoading, let info else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await git.log(info, skip: rows.count)
            let laidOut = await GraphLayout.add(page, to: layout)
            layout = laidOut.layout
            rows += zip(page, laidOut.rows).map(HistoryRow.init)
            graphColumns = max(graphColumns, laidOut.rows.map(\.width).max() ?? 1)
            hasMore = page.count == Git.pageSize
        } catch {
            self.error = error.localizedDescription
        }
    }
}
