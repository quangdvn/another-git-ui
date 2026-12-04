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

/// How an issue or pull request named in a commit message was looked up (M7).
public enum ReferenceLookup: Sendable, Equatable {
    case loading
    case found(ReferenceSummary)
    /// Nothing by that number that the repository's account can see.
    case missing
    case failed(String)
}

/// Issues and pull requests of `repository` by number (M7).
public typealias ReferencesLookup = @Sendable (GitHubRepository, [Int]) async throws -> [Int: ReferenceSummary]

/// The graph's "Working changes" row (M7), drawn right above HEAD's row while the working tree has uncommitted changes.
public struct WorkingRow: Sendable, Equatable {
    /// Its ID in the graph's list and selection; no commit has it.
    public static let id = "working-changes"

    public var status: WorkingStatus
    /// HEAD's commit, whose row it's drawn above.
    public var headID: String
    public var graph: GraphRow

    public init(status: WorkingStatus, headID: String, graph: GraphRow) {
        self.status = status
        self.headID = headID
        self.graph = graph
    }
}

/// Where the graph's selection goes next (M7): HEAD after the first load, then wherever the user jumps.
public struct GraphJump: Sendable, Equatable {
    public var commitID: String
    /// Counts up, so jumping to the same commit again still moves the view.
    public var serial: Int
    /// Asked for by the user, rather than HEAD at the first load.
    public var byUser = false
}

/// Why a jump went nowhere, and the command that fixes it when there is one.
public struct JumpProblem: Sendable, Equatable {
    public var message: String
    public var command: String?

    public init(_ message: String, command: String? = nil) {
        self.message = message
        self.command = command
    }
}

/// A commit on HEAD's branch that its upstream doesn't have yet, or one on the upstream that HEAD doesn't (M7).
public enum RowMark: Sendable, Equatable {
    case unpushed(upstream: String)
    case unpulled(upstream: String)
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
    /// The last jump the graph should show (M7).
    public private(set) var jump: GraphJump?
    /// How many commits a jump is loading to reach its target, while it does.
    public private(set) var jumpLoading: Int?
    /// Why the last jump went nowhere.
    public var jumpProblem: JumpProblem?
    /// The default branch's name for the jump menu, such as `origin/main`.
    public private(set) var defaultBranchName: String?
    /// Each local branch's upstream and ahead/behind, by name (M7).
    public private(set) var tracking: [String: BranchTracking] = [:]
    /// HEAD's commits its upstream doesn't have, and the upstream's that HEAD doesn't (M7).
    public private(set) var unpushed: Set<String> = []
    public private(set) var unpulled: Set<String> = []
    /// The change sizes read so far, for rows that came into view (M7).
    public private(set) var changeSizes: [String: ChangeSize] = [:]
    /// What the graph shows: every branch, or one with its upstream (M7).
    public private(set) var scope: GraphScope = .all
    /// The uncommitted changes as `git status` counts them (M7); nil in a bare repository, or until they're read.
    public private(set) var workingStatus: WorkingStatus?
    /// The graph's "Working changes" row, while there are some and HEAD's row is loaded.
    public private(set) var working: WorkingRow?
    /// Counts up whenever the uncommitted changes may have changed, so their detail reads them again.
    public private(set) var workingRevision = 0
    /// What finds the links in this repository's commit messages: its GitHub repository and the autolink patterns (M7).
    public private(set) var autolinker = Autolinker(repository: nil)
    /// The issues and pull requests looked up so far (M7).
    public private(set) var references: [IssueReference: ReferenceLookup] = [:]
    /// The last place ⌘K asked the view to show (M8).
    public internal(set) var paletteRequest: PaletteRequest?
    @ObservationIgnored var paletteRequests = 0
    /// The tab the repository's page shows (M8).
    public var tab: RepositoryTab = .history
    /// Counts finished loads, so the shown tab can check its list again after each (M8).
    public private(set) var reloads = 0
    /// The tabs' lists, read when the tab first opens and again on each reload; nil until then (M8).
    public internal(set) var branchInfos: [BranchInfo]?
    public internal(set) var tagList: [Tag]?
    public internal(set) var stashList: [Stash]?
    public internal(set) var worktreeList: [Worktree]?
    public internal(set) var contributorList: [Contributor]?
    /// HEAD's newest commits for the Timeline tab, up to `timelineLimit`, and whether it has more (M8).
    public internal(set) var timeline: [TimelineCommit]?
    public internal(set) var timelineIsTruncated = false
    /// Why a tab's list couldn't be read, until it's read again (M8).
    public internal(set) var tabProblems: [RepositoryTab: String] = [:]
    /// Each tag's GitHub release, looked up for the rows in view: nil once looked up when it has none (M8).
    public internal(set) var releases: [String: ReleaseSummary?] = [:]
    @ObservationIgnored let lookUpReleases: ReleasesLookup?
    @ObservationIgnored var releasesWanted: Set<String> = []
    @ObservationIgnored var releasing: Task<Void, Never>?
    /// Branch names on GitHub whose pull requests rows in view asked for, and the task that looks them up together.
    @ObservationIgnored var branchesWanted: Set<String> = []
    @ObservationIgnored var branching: Task<Void, Never>?
    /// Each contributor's picture by their lowercased email, once looked up for the rows in view: nil when there's
    /// none (M8).
    public internal(set) var contributorAvatars: [String: URL?] = [:]
    @ObservationIgnored let lookUpCommitAuthors: CommitAuthorsLookup?
    @ObservationIgnored var avatarsWanted: [String: Contributor] = [:]
    @ObservationIgnored var avatarLooking: Task<Void, Never>?
    /// Contributors whose newest commit GitHub didn't have, asked again after the next load, which a push brings.
    @ObservationIgnored var avatarsUnknown: [String: Contributor] = [:]
    /// The HEAD commit the contributors were counted at; they're counted again only once it moves.
    @ObservationIgnored var contributorsHead: String?
    /// The HEAD commit the timeline was read at; it's read again only once it moves.
    @ObservationIgnored var timelineHead: String?
    /// The user's autolink patterns (Settings ▸ Autolinks), set by the app.
    public var userAutolinks: [CustomAutolink] = [] {
        didSet {
            rebuildAutolinker()
        }
    }

    @ObservationIgnored let git: Git
    @ObservationIgnored let lookUpPullRequests: PullRequestLookup?
    @ObservationIgnored let lookUpBranchPullRequests: BranchPullRequestLookup?
    @ObservationIgnored let lookUpCommitAuthor: CommitAuthorLookup?
    @ObservationIgnored let lookUpReferences: ReferencesLookup?
    /// The repository's own autolinks on GitHub, which only its admins can read (M7).
    @ObservationIgnored let lookUpAutolinks: (@Sendable (GitHubRepository) async throws -> [RepositoryAutolink])?
    @ObservationIgnored private var repositoryAutolinks: [CustomAutolink] = []
    @ObservationIgnored private var hasReadAutolinks = false
    /// References asked for and not yet looked up, and the task that looks them up together.
    @ObservationIgnored private var referencesWanted: Set<IssueReference> = []
    @ObservationIgnored private var referencing: Task<Void, Never>?
    /// Each commit author email's picture while the app runs, nil when no GitHub user has the email (CR-17).
    @ObservationIgnored var authorAvatars: [String: URL?] = [:]
    /// Where the app puts pull request worktrees; nil in tests that don't make any.
    @ObservationIgnored let worktreeRoot: URL?
    @ObservationIgnored var isTreeless = false
    @ObservationIgnored private var layout = GraphLayout()
    /// Whether the repository's view is on screen; a change while it isn't marks the store stale (BF-11).
    @ObservationIgnored private(set) var isShown = false
    @ObservationIgnored private(set) var isStale = false
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var watchingWorkTree: Task<Void, Never>?
    /// The worktree changed while the view was hidden; its status is read again when it's shown (M7).
    @ObservationIgnored private(set) var isWorkingStale = false
    /// Status reads started, so an older one that ends last doesn't win.
    @ObservationIgnored private var statusReads = 0
    @ObservationIgnored private var jumps = 0
    /// Rows in view whose change size isn't read yet, in the order they came in.
    @ObservationIgnored private var sizesWanted: [String] = []
    @ObservationIgnored private var sizing: Task<Void, Never>?
    /// The revisions the loaded rows came from, for the next pages, jumps and searches.
    @ObservationIgnored private(set) var walk: [String]?
    /// Commits loaded past a jump's target, so it doesn't land on the list's last row.
    static let jumpMargin = 200
    /// The history search above the graph (M8), over what the graph shows.
    @ObservationIgnored public private(set) lazy var search: HistorySearchStore = {
        let search = HistorySearchStore(git: git)
        search.source = { [weak self] in self?.searchSource }
        return search
    }()

    public init(repository: Repository, git: Git, lookUpPullRequests: PullRequestLookup? = nil, lookUpBranchPullRequests: BranchPullRequestLookup? = nil,
                lookUpCommitAuthor: CommitAuthorLookup? = nil, lookUpReferences: ReferencesLookup? = nil,
                lookUpAutolinks: (@Sendable (GitHubRepository) async throws -> [RepositoryAutolink])? = nil, lookUpReleases: ReleasesLookup? = nil,
                lookUpCommitAuthors: CommitAuthorsLookup? = nil, worktreeRoot: URL? = nil) {
        self.repository = repository
        self.git = git
        self.lookUpReleases = lookUpReleases
        self.lookUpCommitAuthors = lookUpCommitAuthors
        self.lookUpPullRequests = lookUpPullRequests
        self.lookUpBranchPullRequests = lookUpBranchPullRequests
        self.lookUpCommitAuthor = lookUpCommitAuthor
        self.lookUpReferences = lookUpReferences
        self.lookUpAutolinks = lookUpAutolinks
        self.worktreeRoot = worktreeRoot
    }

    /// For the repository's GitHub remote and the patterns, once either changes.
    private func rebuildAutolinker() {
        let linker = Autolinker(repository: info?.gitHub, custom: userAutolinks + repositoryAutolinks)
        if linker != autolinker {
            autolinker = linker
        }
    }

    /// Looks up issues and pull requests named in commit messages, with the others asked for about then (30 ms), one
    /// query per repository (M7). Each is looked up once while the app runs; one that failed, again when asked.
    public func lookUp(_ wanted: [IssueReference]) {
        guard lookUpReferences != nil, info?.gitHub != nil else { return }
        let new = wanted.filter { reference in
            switch references[reference] {
            case nil, .failed: true
            case .loading, .found, .missing: false
            }
        }
        guard !new.isEmpty else { return }
        for reference in new {
            references[reference] = .loading
        }
        referencesWanted.formUnion(new)
        guard referencing == nil else { return }
        referencing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            await self?.readReferences()
        }
    }

    private func readReferences() async {
        defer { referencing = nil }
        while !referencesWanted.isEmpty, let host = info?.gitHub?.host, let lookUpReferences {
            let wanted = referencesWanted
            referencesWanted = []
            for (_, group) in Dictionary(grouping: wanted, by: { "\($0.owner)/\($0.name)".lowercased() }) {
                let repository = GitHubRepository(host: host, owner: group[0].owner, name: group[0].name)
                let started = ContinuousClock.now
                do {
                    let found = try await lookUpReferences(repository, group.map(\.number))
                    for reference in group {
                        references[reference] = found[reference.number].map(ReferenceLookup.found) ?? .missing
                    }
                    log.notice("repository: looked up \(group.count, privacy: .public) references, \(found.count, privacy: .public) found, in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
                } catch {
                    for reference in group {
                        references[reference] = .failed(error.localizedDescription)
                    }
                }
            }
        }
    }

    /// The repository's own autolinks on GitHub, read once: only its admins can, so most get none.
    private func readRepositoryAutolinks() async {
        guard !hasReadAutolinks, let gitHub = info?.gitHub, let lookUpAutolinks else { return }
        hasReadAutolinks = true
        let autolinks = (try? await lookUpAutolinks(gitHub)) ?? []
        repositoryAutolinks = autolinks.map { CustomAutolink(prefix: $0.keyPrefix, urlTemplate: $0.urlTemplate, isAlphanumeric: $0.isAlphanumeric ?? true) }
        if !autolinks.isEmpty {
            log.notice("repository: read \(autolinks.count, privacy: .public) autolinks of its own")
        }
        rebuildAutolinker()
    }

    /// The picture of the GitHub user behind `commit`'s author email (CR-17), asked once per email. A commit GitHub
    /// doesn't have, such as an unpushed one, isn't remembered: another commit by its author can still answer.
    func authorAvatar(of commit: Commit) async -> URL? {
        let email = commit.authorEmail.lowercased()
        if let known = authorAvatars[email] {
            return known
        }
        guard let gitHub = info?.gitHub, let lookUpCommitAuthor else { return nil }
        var answer = try? await lookUpCommitAuthor(gitHub, commit.id)
        if answer == .unknownCommit {
            answer = await pushedCommitAuthor(email: commit.authorEmail, besides: commit.id)
        }
        switch answer {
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

    /// For a commit GitHub doesn't have yet, such as an unpushed one (BF-20): who wrote the author's newest commit on
    /// the GitHub remote; nil without one.
    func pushedCommitAuthor(email: String, besides id: String) async -> CommitAuthor? {
        guard let gitHub = info?.gitHub, let lookUpCommitAuthor, let remote = info?.gitHubRemote,
              let pushed = try? await git.newestCommit(byEmail: email, onRemote: remote, in: info?.repository ?? repository), pushed != id
        else {
            return nil
        }
        return try? await lookUpCommitAuthor(gitHub, pushed)
    }


    /// Describes the repository and loads its history, both at once: only a detached HEAD needs another walk. A reload
    /// keeps as many commits as were loaded, so the selected one stays. A change git makes meanwhile (BF-11) brings one
    /// more load while the view is shown, including one made while the tabs' lists are read again (M8).
    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        var opensAtHead = info == nil
        repeat {
            isStale = false
            await loadOnce(opensAtHead: opensAtHead)
            await refreshTabs()
            opensAtHead = false
        } while isStale && isShown
        startWatching()
        reloads += 1
    }

    /// `opensAtHead`: the first load jumps to HEAD as soon as the first page shows, before the slower lookups (M7).
    /// `fromTheTop`: a new focus starts again at the first page, rather than keeping as many commits as were loaded.
    private func loadOnce(opensAtHead: Bool, fromTheTop: Bool = false) async {
        let started = ContinuousClock.now
        let limit = fromTheTop ? Git.pageSize : max(Git.pageSize, rows.count)
        do {
            let info: RepositoryInfo
            var page: [Commit]
            if scope == .all {
                async let inspected = git.inspect(URL(fileURLWithPath: repository.path))
                async let firstPage = git.log(repository, limit: limit)
                info = try await inspected
                page = try await firstPage
                if Git.isDetached(info.head) {
                    page = try await git.log(info, limit: limit)
                }
                walk = try await git.walk(.all, in: info)
            } else {
                info = try await git.inspect(URL(fileURLWithPath: repository.path))
                guard let focused = try await git.walk(scope, in: info) else {
                    // The focused branch is gone, or HEAD's has no commits: back to every branch.
                    log.notice("repository: focus has nothing to show; showing every branch")
                    scope = .all
                    return await loadOnce(opensAtHead: opensAtHead, fromTheTop: true)
                }
                walk = focused
                page = try await git.log(info.repository, walk: focused, limit: limit)
            }
            // Read before the rows show, so they show with HEAD selected rather than the newest commit first.
            let headID = opensAtHead ? try? await git.commit(for: .head, in: info) : nil
            let laidOut = await GraphLayout.add(page, to: GraphLayout())
            self.info = info
            rebuildAutolinker()
            layout = laidOut.layout
            rows = zip(page, laidOut.rows).map(HistoryRow.init)
            graphColumns = laidOut.rows.map(\.width).max() ?? 1
            hasMore = page.count == limit
            error = nil
            placeWorkingRow()
            let remote = info.gitHub.map { $0.host == "github.com" ? "github.com" : "other" } ?? "none"
            log.notice("repository: loaded format=\(info.objectFormat, privacy: .public) remote=\(remote, privacy: .public) commits=\(page.count, privacy: .public) columns=\(self.graphColumns, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
            if let headID {
                if rows.contains(where: { $0.id == headID }) {
                    jumps += 1
                    jump = GraphJump(commitID: headID, serial: jumps)
                } else {
                    await performJump(to: .head, quietly: true)
                }
            }
            defaultBranchName = await git.defaultBranchName(in: info.repository)
            await refreshTracking()
            await refreshWorkingStatus()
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
            await readRepositoryAutolinks()
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The view appeared: the first time, or after git changed something while it was away, it loads (BF-11).
    public func appeared() async {
        isShown = true
        if info == nil || isStale {
            await load()
        } else if isWorkingStale {
            await workingTreeEdited(WorkingTreeEdits(isRescan: true))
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

    /// After the first load, reloads whenever git changes HEAD, the refs or the worktrees, in a terminal or anywhere,
    /// and reads the uncommitted changes again whenever the worktree's files or staging area change (M7).
    private func startWatching() {
        guard watching == nil, let repository = info?.repository else { return }
        watching = Task { [weak self, git] in
            guard let directories = try? await git.gitDirectories(of: repository), !directories.isEmpty else { return }
            if !repository.isBare, let gitDirectory = directories.first {
                self?.watchWorkTree(repository, gitDirectory: gitDirectory)
            }
            for await _ in RepositoryWatcher.changes(in: directories) {
                guard let self else { return }
                await self.gitChanged()
            }
        }
    }

    private func watchWorkTree(_ repository: Repository, gitDirectory: String) {
        watchingWorkTree = Task { [weak self] in
            for await edits in RepositoryWatcher.workingTreeEdits(in: repository.path, gitDirectory: gitDirectory) {
                guard let self else { return }
                await self.workingTreeEdited(edits)
            }
        }
    }

    isolated deinit {
        watching?.cancel()
        watchingWorkTree?.cancel()
    }

    /// The worktree's files or staging area changed (M7): `git status` is read again, and the detail too when the
    /// edits touch what it shows. While the view is hidden, that waits until it's shown.
    func workingTreeEdited(_ edits: WorkingTreeEdits) async {
        guard isShown else {
            isWorkingStale = true
            return
        }
        let before = workingStatus
        let changed = await refreshWorkingStatus()
        if !changed, let status = workingStatus, edits.touch(status) || before.map(edits.touch) == true {
            workingRevision += 1
        }
    }

    /// Reads `git status`, which never takes `index.lock` here, and places the working changes' row. Returns whether
    /// the status changed, which also reloads the detail.
    @discardableResult
    func refreshWorkingStatus() async -> Bool {
        guard let repository = info?.repository, !repository.isBare else { return false }
        statusReads += 1
        let read = statusReads
        let status = try? await git.workingStatus(in: repository)
        guard read == statusReads else { return false }
        isWorkingStale = false
        let changed = status != workingStatus
        workingStatus = status
        if changed {
            workingRevision += 1
        }
        placeWorkingRow()
        return changed
    }

    /// Above HEAD's row, while there are uncommitted changes and HEAD's row is loaded.
    private func placeWorkingRow() {
        guard let status = workingStatus, !status.isClean, let head = rows.first(where: { $0.commit.refs.contains(where: \.isHead) }) else {
            working = nil
            return
        }
        let row = WorkingRow(status: status, headID: head.id, graph: head.graph.workingRowAbove())
        if row != working {
            working = row
        }
    }

    /// The row ↑ or ↓ moves to from `id` (M7): the working changes sit between HEAD's row and the one above it.
    public func neighbour(of id: String?, by offset: Int) -> String? {
        guard !rows.isEmpty else { return nil }
        let head = working.flatMap { working in rows.firstIndex { $0.id == working.headID } }
        let position: Int? = if id == WorkingRow.id {
            head
        } else {
            rows.firstIndex { $0.id == id }.map { index in head.map { index >= $0 ? index + 1 : index } ?? index }
        }
        let next = min(max((position ?? -offset) + offset, 0), rows.count + (head == nil ? 0 : 1) - 1)
        guard let head else { return rows[next].id }
        return next == head ? WorkingRow.id : rows[next > head ? next - 1 : next].id
    }

    /// The checked-out branch's upstream and ahead/behind, if it has one.
    public var headTracking: BranchTracking? {
        guard case .branch(let name) = info?.head else { return nil }
        return tracking[name]
    }

    /// Whether `commitID` is one of HEAD's unpushed or unpulled commits.
    public func mark(of commitID: String) -> RowMark? {
        guard let upstream = headTracking?.upstream else { return nil }
        if unpushed.contains(commitID) {
            return .unpushed(upstream: upstream)
        }
        return unpulled.contains(commitID) ? .unpulled(upstream: upstream) : nil
    }

    /// Every branch's ahead/behind from one `for-each-ref`, and HEAD's unpushed and unpulled commits (M7).
    func refreshTracking() async {
        guard let repository = info?.repository else { return }
        async let branches = git.branchTracking(in: repository)
        async let divergence = git.headDivergence(in: repository)
        tracking = (try? await branches) ?? [:]
        let sides = (try? await divergence) ?? nil
        unpushed = sides?.unpushed ?? []
        unpulled = sides?.unpulled ?? []
    }

    /// A row came into view: its change size is read with the others that came in about then, up to 100 at once (M7).
    public func rowAppeared(_ commitID: String) {
        guard changeSizes[commitID] == nil, !sizesWanted.contains(commitID) else { return }
        sizesWanted.append(commitID)
        guard sizing == nil else { return }
        sizing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            await self?.readChangeSizes()
        }
    }

    /// A row left the view before its size was read: it isn't read now.
    public func rowDisappeared(_ commitID: String) {
        sizesWanted.removeAll { $0 == commitID }
    }

    private func readChangeSizes() async {
        defer { sizing = nil }
        while !sizesWanted.isEmpty, let repository = info?.repository {
            let batch = Array(sizesWanted.prefix(100))
            sizesWanted.removeFirst(batch.count)
            guard let sizes = try? await git.changeSizes(of: batch, in: repository) else { return }
            changeSizes.merge(sizes) { $1 }
        }
    }

    /// Selects what `target` names, loading the history down to it first if it's further than the pages loaded: one
    /// walk finds its place, then one `log` loads up to it (M7). A load under way finishes first.
    public func jump(to target: JumpTarget) async {
        while isLoading {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        isLoading = true
        defer { isLoading = false }
        await performJump(to: target, quietly: false)
    }

    /// Shows every branch, or one branch with its upstream (M7), from the first page. The selected commit stays
    /// selected if the new focus has it. A load under way finishes first.
    public func focus(_ scope: GraphScope) async {
        guard scope != self.scope else { return }
        while isLoading {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        }
        isLoading = true
        defer { isLoading = false }
        self.scope = scope
        await loadOnce(opensAtHead: false, fromTheTop: true)
    }

    /// Runs while `isLoading` is held. `quietly`: HEAD at the first load, where finding nothing (an unborn branch)
    /// isn't a problem to show.
    private func performJump(to target: JumpTarget, quietly: Bool) async {
        guard let info else { return }
        jumpProblem = nil
        do {
            guard let id = try await git.commit(for: target, in: info, walk: walk) else {
                if !quietly {
                    jumpProblem = target == .upstream ? await noUpstream(info) : JumpProblem(Self.nothingAt(target))
                }
                return
            }
            if !rows.contains(where: { $0.id == id }) {
                let started = ContinuousClock.now
                var position = try await git.position(of: id, in: info, walk: walk)
                if position == nil, scope != .all, !quietly {
                    // Outside the focus: every branch comes back, then the jump goes on there.
                    scope = .all
                    await loadOnce(opensAtHead: false, fromTheTop: true)
                    if !rows.contains(where: { $0.id == id }) {
                        position = try await git.position(of: id, in: info, walk: walk)
                    }
                }
                if rows.contains(where: { $0.id == id }) {
                    jumps += 1
                    jump = GraphJump(commitID: id, serial: jumps, byUser: !quietly)
                    return
                }
                guard let position else {
                    if !quietly {
                        jumpProblem = JumpProblem("Commit \(id.prefix(7)) isn't on a branch or remote branch the graph shows.")
                    }
                    return
                }
                let count = position + 1 - rows.count + Self.jumpMargin
                jumpLoading = count
                defer { jumpLoading = nil }
                let page = try await git.log(info.repository, walk: walk ?? Git.allWalk(info), skip: rows.count, limit: count)
                let laidOut = await GraphLayout.add(page, to: layout)
                layout = laidOut.layout
                rows += zip(page, laidOut.rows).map(HistoryRow.init)
                graphColumns = max(graphColumns, laidOut.rows.map(\.width).max() ?? 1)
                hasMore = page.count == count
                placeWorkingRow()
                log.notice("repository: jumped \(position, privacy: .public) commits deep, loading \(page.count, privacy: .public), in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
            }
            jumps += 1
            jump = GraphJump(commitID: id, serial: jumps, byUser: !quietly)
        } catch {
            jumpProblem = JumpProblem(error.localizedDescription)
        }
    }

    /// Why HEAD has no upstream, and the fix: tracking the remote's branch of that name, or pushing it there first.
    private func noUpstream(_ info: RepositoryInfo) async -> JumpProblem {
        guard case .branch(let branch) = info.head else {
            return JumpProblem(Self.nothingAt(.upstream))
        }
        guard let remote = info.gitHubRemote ?? info.remotes.first?.name else {
            return JumpProblem("\(branch) has no upstream: this repository has no remote.")
        }
        if await git.hasRemoteBranch(branch, on: remote, in: info.repository) {
            return JumpProblem("\(branch) doesn't track \(remote)/\(branch) yet. To track it, run:",
                               command: Git.commandLine(["branch", "--set-upstream-to=\(remote)/\(branch)"]))
        }
        return JumpProblem("\(branch) isn't on \(remote) yet, so it has no upstream. To push it and track it, run:",
                           command: Git.commandLine(["push", "-u", remote, branch]))
    }

    static func nothingAt(_ target: JumpTarget) -> String {
        switch target {
        case .head:
            "The checked-out branch has no commits yet."
        case .upstream:
            "HEAD isn't on a branch, so it has no upstream."
        case .mergeBase:
            "There's no default branch to compare with (origin/HEAD, main or master), or it shares no history with HEAD."
        case .revision(let text):
            "No commit is named \u{201C}\(text)\u{201D}. Try a SHA, a branch, a tag or a date such as 2026-12-01."
        case .date(let date):
            "No commit on these branches was made by \(date.formatted(date: .abbreviated, time: .omitted))."
        }
    }

    /// The next page, when the list scrolls to its end.
    public func loadMore() async {
        guard hasMore, !isLoading, let info else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await git.log(info.repository, walk: walk ?? Git.allWalk(info), skip: rows.count)
            let laidOut = await GraphLayout.add(page, to: layout)
            layout = laidOut.layout
            rows += zip(page, laidOut.rows).map(HistoryRow.init)
            graphColumns = max(graphColumns, laidOut.rows.map(\.width).max() ?? 1)
            hasMore = page.count == Git.pageSize
            placeWorkingRow()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
