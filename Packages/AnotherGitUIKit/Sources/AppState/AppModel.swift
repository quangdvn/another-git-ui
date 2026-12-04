import Foundation
import GHAuth
import GitEngine
import GitHubAPI
import Observation
import Shell

/// The app's long-lived state: the gh setup check, the accounts, each account's inbox, and the linked repositories.
/// It outlives the window, so the menu bar keeps working when the window is closed.
@MainActor
@Observable
public final class AppModel {
    public let setup: SetupCheckStore
    public let accounts: AccountsStore
    public let repositories: RepositoriesStore
    /// Which account each linked repository belongs to (CR-03).
    public let repositoryAccounts: RepositoryAccounts
    public let navigation = Navigation()
    public let palette: CommandPaletteStore
    /// Opens the main window, or brings it forward. Set by a view that's always there (the menu-bar label),
    /// because only views can open SwiftUI windows; App Intents and the hot key call it.
    @ObservationIgnored public var openMainWindow: (() -> Void)?

    private struct Session {
        let client: GitHubClient
        let inbox: InboxStore
        let poller: NotificationsPoller
    }

    @ObservationIgnored private var sessions: [AccountID: Session] = [:]
    @ObservationIgnored private var pullRequests: [String: PullRequestStore] = [:]
    /// Pull requests opened from a linked repository, read with that repository's account (CR-13).
    @ObservationIgnored private var pullRequestAccounts: [PullRequestSummary.ID: AccountID] = [:]
    /// The paths of each repository's open pull requests, for the files' review order (M9).
    @ObservationIgnored private let openPullRequests = OpenPullRequestsCache()
    @ObservationIgnored var histories: [Repository: RepositoryStore] = [:]
    /// Reads the shown repository's tags and files for the palette that just opened (M8).
    @ObservationIgnored private var paletteReading: Task<Void, Never>?
    @ObservationIgnored let git: Git
    /// Where pull request worktrees go: the app's own folder, so it can list and remove exactly the ones it made.
    public let worktreeRoot: URL
    @ObservationIgnored private let runner: any CommandRunner
    @ObservationIgnored private let notifier: any ReviewRequestNotifier
    @ObservationIgnored private let tokens: TokenProvider
    @ObservationIgnored private let files: any FileStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeTransport: @Sendable () -> any HTTPTransport
    /// Sent with every GitHub request: "AnotherGitUI/<version>" from the app's bundle.
    @ObservationIgnored private let userAgent: String
    /// Whether a newer public release exists (M6 step 8).
    public let updates: UpdateCheck
    /// Whether the app is in front; the inbox refreshes by itself only then.
    @ObservationIgnored private let isAppActive: @MainActor () -> Bool
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var pendingCheck: Task<Void, Never>?
    /// gh at the path the setup check found; used for `gh auth switch`.
    @ObservationIgnored private var gh: GhCLI
    @ObservationIgnored private var avatarRequests: Set<AccountID> = []
    /// Why the last `gh auth switch` failed; the app still shows the account that was picked.
    public private(set) var accountSwitchError: String?
    /// The walkthrough is open (CR-11).
    public private(set) var isWalkthroughShown = false
    /// The user's own autolink patterns (Settings ▸ Autolinks), for every repository (M7).
    public private(set) var customAutolinks: [CustomAutolink]
    /// At launch, until each linked repository's account is worked out, so the sidebar can show them all at once, each
    /// in its section (BF-18). It also ends when gh has no account, or after `groupingTimeLimit`.
    public private(set) var isGroupingRepositories = true
    /// The longest the sidebar waits for the repositories' sections at launch (BF-18).
    static let groupingTimeLimit: Duration = .seconds(5)
    @ObservationIgnored private let createdAt = ContinuousClock.now
    /// Bumping it opens the walkthrough again for people who saw an older one. 2: the pages cover 0.2.0 (CR-18).
    public static let walkthroughVersion = 2

    public init(
        runner: any CommandRunner,
        setupCheck: SetupCheck,
        files: any FileStore,
        notifier: any ReviewRequestNotifier,
        defaults: UserDefaults = .standard,
        worktreeRoot: URL = URL.applicationSupportDirectory.appending(path: "AnotherGitUI/Worktrees", directoryHint: .isDirectory),
        isAppActive: @escaping @MainActor () -> Bool = { true },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        userAgent: String = "AnotherGitUI",
        appVersion: String = "0",
        makeTransport: @escaping @Sendable () -> any HTTPTransport
    ) {
        self.worktreeRoot = worktreeRoot
        self.runner = runner
        self.notifier = notifier
        self.isAppActive = isAppActive
        self.sleep = sleep
        self.setup = SetupCheckStore(setupCheck: setupCheck)
        self.accounts = AccountsStore(defaults: defaults)
        self.gh = GhCLI(path: GhLocator.knownPaths[0], runner: runner)
        self.tokens = TokenProvider(cli: gh)
        let git = Git(runner: runner)
        self.git = git
        self.repositories = RepositoriesStore(git: git, defaults: defaults)
        self.repositoryAccounts = RepositoryAccounts(defaults: defaults)
        self.palette = CommandPaletteStore(defaults: defaults)
        self.files = files
        self.defaults = defaults
        self.makeTransport = makeTransport
        self.userAgent = userAgent
        self.updates = UpdateCheck(currentVersion: appVersion, feed: ReleaseFeed(transport: makeTransport(), userAgent: userAgent), defaults: defaults)
        customAutolinks = defaults.data(forKey: SettingsKey.autolinks).flatMap { try? JSONDecoder().decode([CustomAutolink].self, from: $0) } ?? []
        // Before any window exists: the app reopens where it was (CR-16), and the saved account's cached inbox is in
        // the first frame.
        navigation.restore(from: defaults, repositories: repositories.repositories)
        _ = inbox
    }

    /// The selected account's inbox.
    public var inbox: InboxStore? {
        accounts.selection.flatMap(inbox(for:))
    }

    public func inbox(for account: AccountID) -> InboxStore? {
        session(for: account)?.inbox
    }

    /// What the command palette can find at once: the inbox's pull requests (each once, in its first section), the
    /// linked repositories, the shown repository's views and branches (M8), then the commands.
    public var paletteItems: [PaletteItem] {
        var items = inboxPullRequests.map { PaletteItem.pullRequest($0.pullRequest, in: $0.section) }
        items += repositories.repositories.map(PaletteItem.repository)
        items += shownRepository?.paletteItems ?? []
        items += PaletteCommand.all(accounts: accounts.accounts.map(\.id), selected: accounts.selection).map(PaletteItem.command)
        return items
    }

    /// The repository on screen, if one is.
    var shownRepository: RepositoryStore? {
        guard case .repository(let repository) = navigation.sidebar else { return nil }
        return histories[repository]
    }

    /// The selected account's inbox pull requests, each once, in the first section that has it.
    public var inboxPullRequests: [(pullRequest: PullRequestSummary, section: InboxSection)] {
        guard let inbox = inbox?.inbox else { return [] }
        var seen = Set<PullRequestSummary.ID>()
        return InboxSection.allCases.flatMap { section in
            inbox[section].pullRequests.filter { seen.insert($0.id).inserted }.map { ($0, section) }
        }
    }

    /// Opens the command palette with what it can find now, or closes it. In a repository, its loaded commits, tags
    /// and files join once git has read them (M8).
    public func togglePalette() {
        if !navigation.isPaletteShown {
            let shown = shownRepository
            var lookUp: (@MainActor (String) async -> PaletteItem?)?
            if let shown {
                lookUp = { text in await shown.paletteCommit(text) }
            }
            palette.open(paletteItems, repositoryName: shown?.repository.name, lookUp: lookUp)
            paletteReading?.cancel()
            if let shown {
                paletteReading = Task { [palette] in
                    let items = await shown.readPaletteItems()
                    guard !Task.isCancelled else { return }
                    await palette.add(items)
                }
            }
        }
        navigation.isPaletteShown.toggle()
    }

    /// The detail store for a pull request, kept while the app runs. It uses an account on the pull request's own
    /// host (a GHES or GHE.com one can be open while a github.com account is shown), or, for one opened from a linked
    /// repository, that repository's account (CR-13).
    public func pullRequest(_ summary: PullRequestSummary) -> PullRequestStore? {
        guard let host = summary.url.host() ?? accounts.selection?.host,
              let account = pullRequestAccounts[summary.id] ?? accounts.account(forHost: host), let client = session(for: account)?.client
        else {
            return nil
        }
        let key = "\(account.storageKey)#\(summary.id)"
        if let store = pullRequests[key] {
            return store
        }
        let store = PullRequestStore(summary: summary, client: client, openPullRequestsCache: openPullRequests)
        pullRequests[key] = store
        return store
    }

    /// The history of a linked repository, kept while the app runs.
    public func repository(_ repository: Repository) -> RepositoryStore {
        if let store = histories[repository] {
            return store
        }
        let store = RepositoryStore(repository: repository, git: git, lookUpPullRequests: { [weak self] gitHub, ids in
            guard let client = await self?.client(for: repository, host: gitHub.host) else { return [:] }
            return try await client.pullRequests(forCommits: ids, owner: gitHub.owner, name: gitHub.name)
        }, lookUpBranchPullRequests: { [weak self] gitHub, names in
            guard let client = await self?.client(for: repository, host: gitHub.host) else { throw CancellationError() }
            return try await client.branchPullRequests(names, owner: gitHub.owner, name: gitHub.name)
        }, lookUpCommitAuthor: { [weak self] gitHub, id in
            guard let client = await self?.client(for: repository, host: gitHub.host) else { return .unknownCommit }
            return try await client.commitAuthor(id, owner: gitHub.owner, name: gitHub.name)
        }, lookUpReferences: { [weak self] gitHub, numbers in
            guard let client = await self?.client(for: repository, host: gitHub.host) else { throw CancellationError() }
            return try await client.references(numbers, owner: gitHub.owner, name: gitHub.name)
        }, lookUpAutolinks: { [weak self] gitHub in
            guard let client = await self?.client(for: repository, host: gitHub.host) else { return [] }
            return try await client.repositoryAutolinks(owner: gitHub.owner, name: gitHub.name)
        }, lookUpReleases: { [weak self] gitHub, tags in
            guard let client = await self?.client(for: repository, host: gitHub.host) else { throw CancellationError() }
            return try await client.releases(forTags: tags, owner: gitHub.owner, name: gitHub.name)
        }, lookUpCommitAuthors: { [weak self] gitHub, ids in
            guard let client = await self?.client(for: repository, host: gitHub.host) else { throw CancellationError() }
            return try await client.commitAuthors(ids, owner: gitHub.owner, name: gitHub.name)
        }, worktreeRoot: worktreeRoot)
        store.userAutolinks = customAutolinks
        histories[repository] = store
        return store
    }

    /// Saves the user's autolink patterns and gives them to every repository (M7).
    public func setCustomAutolinks(_ autolinks: [CustomAutolink]) {
        customAutolinks = autolinks
        defaults.set(try? JSONEncoder().encode(autolinks), forKey: SettingsKey.autolinks)
        for store in histories.values {
            store.userAutolinks = autolinks
        }
    }

    /// Opens a linked repository's pull request in the app, read with the repository's own account (CR-03), which can
    /// see it even when the account in the toolbar can't (CR-13).
    public func openPullRequest(_ number: Int, in repository: Repository) async -> LinkOutcome {
        guard let gitHub = histories[repository]?.info?.gitHub,
              let account = account(for: repository, host: gitHub.host), let client = session(for: account)?.client
        else {
            return .failed("No gh account is signed in to this repository's host. Sign in with gh, then check again in Setup.")
        }
        do {
            let summary = try await client.pullRequestSummary(repository: gitHub.fullName, number: number)
            pullRequestAccounts[summary.id] = account
            navigation.sidebar = .pullRequest(summary)
            log.notice("pull requests: opened one from a repository")
            return .opened
        } catch {
            log.error("pull requests: opening one from a repository failed: \(String(describing: error), privacy: .private)")
            return .failed(error.localizedDescription)
        }
    }

    /// A client for `host`: the selected account's when it's on that host, else the first signed-in account there.
    func client(forHost host: String) -> GitHubClient? {
        accounts.account(forHost: host).flatMap { session(for: $0)?.client }
    }

    /// A linked repository's account: its own (CR-03), else one for its host.
    func account(for repository: Repository, host: String) -> AccountID? {
        if let account = repositoryAccounts.account(for: repository), account.host == host, session(for: account) != nil {
            return account
        }
        return accounts.account(forHost: host)
    }

    /// A linked repository's client: its own account's (CR-03), else one for its host.
    func client(for repository: Repository, host: String) -> GitHubClient? {
        account(for: repository, host: host).flatMap { session(for: $0)?.client }
    }

    /// The linked repositories for the sidebar: each account's, in the accounts' fixed order, then GitHub repositories
    /// no account could be matched to, then local-only ones. Picking another account never reorders them (CR-05).
    /// Until detection has run, one group. Pinned repositories are listed apart (CR-06).
    public var repositoryGroups: [RepositoryGroup] {
        var byAccount: [AccountID: [Repository]] = [:]
        var other: [Repository] = []
        var local: [Repository] = []
        var pending: [Repository] = []
        for repository in repositories.repositories where !repositories.isPinned(repository) {
            switch group(of: repository) {
            case .account(let account): byAccount[account, default: []].append(repository)
            case .other: other.append(repository)
            case .localOnly: local.append(repository)
            case .pending: pending.append(repository)
            }
        }
        var groups = accounts.accounts.map(\.id).compactMap { account in byAccount[account].map { RepositoryGroup(kind: .account(account), repositories: $0) } }
        if !other.isEmpty { groups.append(RepositoryGroup(kind: .other, repositories: other)) }
        if !local.isEmpty { groups.append(RepositoryGroup(kind: .localOnly, repositories: local)) }
        if !pending.isEmpty { groups.append(RepositoryGroup(kind: .pending, repositories: pending)) }
        return groups
    }

    /// The group `repository` sits in when it isn't pinned.
    func group(of repository: Repository) -> RepositoryGroup.Kind {
        switch repositoryAccounts.states[repository] {
        case .account(let account, _) where accounts.accounts.contains(where: { $0.id == account }): .account(account)
        case .account, .unknown: .other
        case .localOnly: .localOnly
        case nil: .pending
        }
    }

    /// Whether `repository` can be dropped on `destination` (CR-07). Any repository can be pinned or go back to its own
    /// group, and a GitHub repository can move to another account on its host. Other GitHub and Local only take only
    /// their own repositories, since a drop there wouldn't say which account to use.
    public func canMove(_ repository: Repository, to destination: RepositoryDropTarget) -> Bool {
        guard case .group(let kind) = destination, kind != group(of: repository) else { return true }
        guard case .account(let account) = kind else { return false }
        switch repositoryAccounts.states[repository] {
        case .account(let current, _): return current.host == account.host
        case .unknown(let gitHub): return gitHub.host == account.host
        case .localOnly, nil: return false
        }
    }

    /// Drops `repository` at `index` of `destination`'s rows (CR-07): it's reordered, pinned or unpinned, and moving it
    /// to another account's group makes that its account.
    public func move(_ repository: Repository, to destination: RepositoryDropTarget, at index: Int) async {
        guard canMove(repository, to: destination) else { return }
        switch destination {
        case .pinned:
            repositories.pin(repository, at: index)
        case .group(let kind):
            let rows = repositoryGroups.first { $0.kind == kind }?.repositories ?? []
            repositories.setPinned(false, repository)
            repositories.move(repository, before: index < rows.count ? rows[index] : nil)
            if case .account(let account) = kind, group(of: repository) != kind {
                await chooseAccount(account, for: repository)
            }
        }
    }

    /// Works out which account each linked repository belongs to. Histories already open whose account turned out
    /// to be another one reload, so their commits look up their pull requests with it.
    public func refreshRepositoryAccounts(_ only: [Repository]? = nil) async {
        let ids = accounts.accounts.map(\.id)
        guard !ids.isEmpty else {
            if only == nil {
                endGrouping("no gh account")
            }
            return
        }
        let before = repositoryAccounts.states
        let git = git
        let lookup = RepositoryAccounts.Lookup(
            inspect: { try? await git.inspect(URL(fileURLWithPath: $0.path)) },
            keys: { [weak self] account in try? await self?.session(for: account)?.client.userKeys() },
            access: { [weak self] account, repository in try? await self?.session(for: account)?.client.repositoryAccess(owner: repository.owner, name: repository.name) }
        )
        await repositoryAccounts.refresh(only ?? repositories.repositories, accounts: ids, lookup: lookup)
        if only == nil {
            endGrouping("worked out")
        }
        for (repository, store) in histories where before[repository] != repositoryAccounts.states[repository] {
            Task { await store.load() }
        }
        log.notice("repositories: accounts \(self.repositoryGroups.map { "\($0.repositories.count)" }.joined(separator: "/"), privacy: .public)")
    }

    /// Uses `account` for `repository` from now on; nil goes back to detecting it.
    public func chooseAccount(_ account: AccountID?, for repository: Repository) async {
        repositoryAccounts.setChoice(account, for: repository)
        await refreshRepositoryAccounts([repository])
    }

    /// Removes the repository from the list. Its files stay as they are.
    public func unlink(_ repository: Repository) {
        repositories.remove(repository)
        repositoryAccounts.forget(repository)
        histories[repository] = nil
    }

    /// Each account gets one client (its own URLSession and ETags), shared by its inbox and poller.
    private func session(for account: AccountID) -> Session? {
        if let session = sessions[account] {
            return session
        }
        guard let host = GitHubHost(account.host) else {
            return nil
        }
        let tokens = tokens
        let client = GitHubClient(host: host, transport: makeTransport(), userAgent: userAgent) { rejected in
            if let rejected {
                await tokens.invalidate(account, rejected: rejected)
            }
            return try await tokens.token(for: account)
        }
        let inbox = InboxStore(account: account, files: files, fetch: { try await client.inbox() }, lookUp: { try await client.openPullRequestSummaries($0) })
        inbox.showSnapshot()
        let session = Session(client: client, inbox: inbox, poller: NotificationsPoller { try await client.notifications() })
        sessions[account] = session
        return session
    }

    /// For the app's lifetime: check gh and refresh, then re-check after every login, logout or switch
    /// made in a terminal, poll notifications for new review requests, and keep the inbox fresh.
    public func run() async {
        Task { await self.stopGroupingAfterTimeLimit() }
        Task { await self.updates.follow() }
        await check()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.watchGhConfig() }
            group.addTask { await self.pollNotifications() }
            group.addTask { await self.refreshInboxPeriodically() }
        }
    }

    /// How often the inbox refreshes by itself while the app is active.
    static let inboxRefreshInterval: Duration = .seconds(5 * 60)

    /// Notifications only bring in new review requests, so without this the inbox's checks and review states go stale
    /// (BF-14). An inactive app skips its turn; ⌘R or an account switch still refresh at once.
    func refreshInboxPeriodically() async {
        while !Task.isCancelled {
            try? await sleep(Self.inboxRefreshInterval)
            if !Task.isCancelled, isAppActive() {
                await inbox?.refresh()
            }
        }
    }

    private func watchGhConfig() async {
        for await _ in GhConfigWatcher.changes(in: GhConfigWatcher.directory()) {
            log.notice("gh config changed")
            await check()
        }
    }

    /// Polls the selected account's notifications. In steady state these are 304s, which cost no rate limit.
    private func pollNotifications() async {
        while !Task.isCancelled {
            var interval: Duration = .seconds(60)
            if let account = accounts.selection, let session = session(for: account) {
                do {
                    let result = try await session.poller.poll()
                    interval = result.interval
                    let remaining = await session.client.rateLimits["core"]?.remaining ?? -1
                    log.notice("notifications: \(result.isNotModified ? "304" : "200", privacy: .public) new=\(result.candidates.count, privacy: .public) remaining=\(remaining, privacy: .public) next=\(Int(interval / .seconds(1)), privacy: .public)s")
                    await session.inbox.takeNotifications(result.threads)
                    if !result.candidates.isEmpty {
                        await session.inbox.refresh()
                        let requests = NotificationsPoller.reviewRequests(result.candidates, in: session.inbox.inbox?[.reviewRequested] ?? .init(totalCount: 0, pullRequests: []))
                        log.notice("notifications: review requests=\(requests.count, privacy: .public) of \(result.candidates.count, privacy: .public)")
                        if !requests.isEmpty, defaults.bool(forKey: SettingsKey.notifyReviewRequests) {
                            await notifier.post(requests)
                        }
                    }
                } catch {
                    log.error("notifications: poll failed: \(String(describing: error), privacy: .private)")
                }
            }
            try? await Task.sleep(for: interval)
        }
    }

    /// Asks macOS for permission to show notifications; called when the user turns them on in Settings.
    public func requestNotificationPermission() async -> Bool {
        await notifier.requestPermission()
    }

    /// Re-runs the setup check, updates the accounts and refreshes the selected inbox.
    public func check() async {
        let override = defaults.string(forKey: SettingsKey.ghPath).flatMap { $0.isEmpty ? nil : $0 }
        await setup.refresh(ghPathOverride: override)
        guard let report = setup.report else { return }
        if let location = report.gh {
            gh = GhCLI(path: location.path, runner: runner)
            await tokens.use(gh)
        }
        accounts.update(from: report)
        showWalkthroughIfNew()
        loadAvatars()
        // The repositories' accounts are worked out while the inbox refreshes, not after it (BF-18).
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.inbox?.refresh() }
            group.addTask { await self.refreshRepositoryAccounts() }
        }
    }

    /// The sidebar stops waiting for the repositories' sections after `groupingTimeLimit` at the latest (BF-18).
    func stopGroupingAfterTimeLimit() async {
        try? await sleep(Self.groupingTimeLimit)
        endGrouping("time limit")
    }

    private func endGrouping(_ reason: String) {
        guard isGroupingRepositories else { return }
        isGroupingRepositories = false
        log.notice("repositories: sections shown after \(Int((ContinuousClock.now - self.createdAt) / .milliseconds(1)), privacy: .public) ms (\(reason, privacy: .public))")
    }

    /// Each account's avatar for the toolbar and its menu: `GET /user`, once per account and launch.
    private func loadAvatars() {
        for account in accounts.accounts where accounts.avatars[account.id] == nil && !avatarRequests.contains(account.id) {
            guard let client = session(for: account.id)?.client else { continue }
            avatarRequests.insert(account.id)
            Task {
                if let viewer = try? await client.viewer() {
                    accounts.setAvatar(viewer.avatarURL, for: account.id)
                } else {
                    avatarRequests.remove(account.id)
                }
            }
        }
    }

    /// A check shortly after the last call, e.g. while a path is typed in Settings.
    public func scheduleCheck() {
        pendingCheck?.cancel()
        pendingCheck = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await check()
        }
    }

    /// Shows `account`. With Settings ▸ Accounts ▸ "Also switch gh's active account" on, gh switches too (CR-04);
    /// if that fails, the app still shows the account and says why.
    public func select(_ account: AccountID) async {
        accounts.select(account)
        if defaults.bool(forKey: SettingsKey.switchGhAccount), accounts.accounts.contains(where: { $0.id == account && !$0.isActive }) {
            do {
                try await gh.switchAccount(host: account.host, login: account.login)
                // Else the toolbar menu and Setup keep the previous active account, and picking that one again
                // wouldn't switch gh back (BF-06).
                accounts.markActive(account)
                setup.markActive(account)
                accountSwitchError = nil
                log.notice("accounts: switched gh's active account")
            } catch {
                accountSwitchError = error.localizedDescription
                log.error("accounts: gh auth switch failed: \(String(describing: error), privacy: .private)")
            }
        }
        await inbox?.refresh()
    }

    /// Opens the walkthrough once per version, after Setup has passed (CR-11).
    func showWalkthroughIfNew() {
        guard setup.report?.isReady == true, defaults.integer(forKey: SettingsKey.walkthroughVersion) < Self.walkthroughVersion else { return }
        isWalkthroughShown = true
    }

    /// From the App and Help menus, whatever was seen before.
    public func showWalkthrough() {
        isWalkthroughShown = true
    }

    /// Done or Skip: it won't open by itself again until a new version.
    public func finishWalkthrough() {
        defaults.set(Self.walkthroughVersion, forKey: SettingsKey.walkthroughVersion)
        isWalkthroughShown = false
    }

    public func clearAccountSwitchError() {
        accountSwitchError = nil
    }
}
