import Foundation
import GHAuth
import GitHubAPI
import Observation
import Shell

/// The app's long-lived state: the gh setup check, the accounts, and each account's inbox.
/// It outlives the window, so the menu bar keeps working when the window is closed.
@MainActor
@Observable
public final class AppModel {
    public let setup: SetupCheckStore
    public let accounts: AccountsStore

    @ObservationIgnored private var inboxes: [AccountID: InboxStore] = [:]
    @ObservationIgnored private let runner: any CommandRunner
    @ObservationIgnored private let tokens: TokenProvider
    @ObservationIgnored private let files: any FileStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let makeTransport: @Sendable () -> any HTTPTransport
    @ObservationIgnored private var pendingCheck: Task<Void, Never>?

    public init(
        runner: any CommandRunner,
        setupCheck: SetupCheck,
        files: any FileStore,
        defaults: UserDefaults = .standard,
        makeTransport: @escaping @Sendable () -> any HTTPTransport
    ) {
        self.runner = runner
        self.setup = SetupCheckStore(setupCheck: setupCheck)
        self.accounts = AccountsStore(defaults: defaults)
        self.tokens = TokenProvider(cli: GhCLI(path: GhLocator.knownPaths[0], runner: runner))
        self.files = files
        self.defaults = defaults
        self.makeTransport = makeTransport
        // Before any window exists: the saved account's cached inbox is in the first frame.
        _ = inbox
    }

    /// The selected account's inbox.
    public var inbox: InboxStore? {
        accounts.selection.flatMap(inbox(for:))
    }

    public func inbox(for account: AccountID) -> InboxStore? {
        if let store = inboxes[account] {
            return store
        }
        guard let host = GitHubHost(account.host) else {
            return nil
        }
        let tokens = tokens
        let client = GitHubClient(host: host, transport: makeTransport()) { refresh in
            if refresh {
                await tokens.invalidate(account)
            }
            return try await tokens.token(for: account)
        }
        let store = InboxStore(account: account, files: files) { try await client.inbox() }
        store.showSnapshot()
        inboxes[account] = store
        return store
    }

    /// For the app's lifetime: check gh, refresh, then re-check after every login, logout or
    /// switch made in a terminal.
    public func run() async {
        await check()
        for await _ in GhConfigWatcher.changes(in: GhConfigWatcher.directory()) {
            log.notice("gh config changed")
            await check()
        }
    }

    /// Re-runs the setup check, updates the accounts and refreshes the selected inbox.
    public func check() async {
        let override = defaults.string(forKey: SettingsKey.ghPath).flatMap { $0.isEmpty ? nil : $0 }
        await setup.refresh(ghPathOverride: override)
        guard let report = setup.report else { return }
        if let gh = report.gh {
            await tokens.use(GhCLI(path: gh.path, runner: runner))
        }
        accounts.update(from: report)
        await inbox?.refresh()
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

    public func select(_ account: AccountID) async {
        accounts.select(account)
        await inbox?.refresh()
    }
}
