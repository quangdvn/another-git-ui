import Foundation
import GHAuth
import Observation

/// The accounts the app can use, and which one is shown. Selecting one never runs `gh auth switch`.
@MainActor
@Observable
public final class AccountsStore {
    public private(set) var accounts: [GhAccount] = []
    /// Restored at launch, before gh is checked, so the cached inbox can show immediately.
    public private(set) var selection: AccountID?
    /// Each account's avatar, from `GET /user`.
    public private(set) var avatars: [AccountID: URL] = [:]

    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selection = defaults.string(forKey: SettingsKey.selectedAccount).flatMap(AccountID.init(storageKey:))
    }

    /// Keeps the selection while that account still works; otherwise picks gh's active account.
    public func update(from report: SetupReport) {
        accounts = report.accounts.filter { $0.status == .ok }
        if let selection, accounts.contains(where: { $0.id == selection }) {
            return
        }
        let fallback = accounts.first { $0.isActive && $0.host == "github.com" } ?? accounts.first { $0.isActive } ?? accounts.first
        store(fallback?.id)
    }

    /// The account for `host`: the shown one when it's on that host, else gh's active account there, else the first
    /// signed-in one.
    public func account(forHost host: String) -> AccountID? {
        if let selection, selection.host == host {
            return selection
        }
        return (accounts.first { $0.id.host == host && $0.isActive } ?? accounts.first { $0.id.host == host })?.id
    }

    public func setAvatar(_ url: URL?, for account: AccountID) {
        avatars[account] = url
    }

    /// gh's active account on `account`'s host is now `account`, because the app switched it (BF-06).
    public func markActive(_ account: AccountID) {
        accounts.markActive(account)
    }

    public func select(_ account: AccountID) {
        guard accounts.contains(where: { $0.id == account }) else { return }
        store(account)
    }

    private func store(_ account: AccountID?) {
        selection = account
        defaults.set(account?.storageKey, forKey: SettingsKey.selectedAccount)
    }
}
