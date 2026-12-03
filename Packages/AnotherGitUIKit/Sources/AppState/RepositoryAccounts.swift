import Foundation
import GHAuth
import GitEngine
import GitHubAPI
import Observation

/// Which gh account each linked repository belongs to (CR-03), so its GitHub lookups use an account that can see
/// it. Results stay in memory; only the user's choices are saved.
@MainActor
@Observable
public final class RepositoryAccounts {
    public enum Source: Sendable, Equatable {
        /// The user chose it (Account ▸ <login>).
        case chosen
        /// The SSH key the remote's host uses (its file name) is on this account.
        case sshKey(String)
        /// The remote's URL is `https://<login>@…`.
        case httpsUser
        /// The only signed-in account that can see the repository.
        case onlyAccess
        /// The only one of several that can push to it.
        case onlyPush
        /// The repository belongs to this account.
        case owner
    }

    public enum State: Sendable, Equatable {
        case account(AccountID, Source)
        /// A GitHub repository no rule could place: its lookups use the shown account.
        case unknown(GitHubRepository)
        /// No GitHub remote.
        case localOnly
    }

    /// What detection reads from git, `~/.ssh` and GitHub, so tests can stand in for them.
    public struct Lookup: Sendable {
        public var inspect: @Sendable (Repository) async -> RepositoryInfo?
        public var keys: @Sendable (AccountID) async -> Set<String>?
        public var access: @Sendable (AccountID, GitHubRepository) async -> RepositoryAccess?
        public var publicKey: @Sendable (String) -> String?

        public init(
            inspect: @escaping @Sendable (Repository) async -> RepositoryInfo?,
            keys: @escaping @Sendable (AccountID) async -> Set<String>?,
            access: @escaping @Sendable (AccountID, GitHubRepository) async -> RepositoryAccess?,
            publicKey: @escaping @Sendable (String) -> String? = RepositoryAccounts.publicKey(forIdentityFile:)
        ) {
            self.inspect = inspect
            self.keys = keys
            self.access = access
            self.publicKey = publicKey
        }
    }

    public private(set) var states: [Repository: State] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    /// Lookups in flight or done: repositories worked out at the same time share one request.
    @ObservationIgnored private var keys: [AccountID: Task<Set<String>?, Never>] = [:]
    @ObservationIgnored private var access: [String: Task<RepositoryAccess?, Never>] = [:]

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func account(for repository: Repository) -> AccountID? {
        if case .account(let account, _) = states[repository] {
            return account
        }
        return nil
    }

    public func choice(for repository: Repository) -> AccountID? {
        choices[repository.path].flatMap(AccountID.init(storageKey:))
    }

    /// Saves the user's choice; nil goes back to detecting it.
    public func setChoice(_ account: AccountID?, for repository: Repository) {
        var choices = choices
        choices[repository.path] = account?.storageKey
        defaults.set(choices, forKey: SettingsKey.repositoryAccounts)
    }

    public func forget(_ repository: Repository) {
        states[repository] = nil
        setChoice(nil, for: repository)
    }

    private var choices: [String: String] {
        defaults.dictionary(forKey: SettingsKey.repositoryAccounts) as? [String: String] ?? [:]
    }

    /// Works out the account of each of `repositories`, all at the same time (BF-18). Keys and access answers are
    /// cached, and shared while in flight, so most repositories need no request at all.
    public func refresh(_ repositories: [Repository], accounts: [AccountID], lookup: Lookup) async {
        await withTaskGroup(of: (Repository, State).self) { group in
            for repository in repositories {
                group.addTask { (repository, await self.detect(repository, accounts: accounts, lookup: lookup)) }
            }
            for await (repository, state) in group {
                states[repository] = state
            }
        }
    }

    func detect(_ repository: Repository, accounts: [AccountID], lookup: Lookup) async -> State {
        guard let info = await lookup.inspect(repository),
              let remote = info.remotes.first(where: { $0.name == "origin" && $0.gitHub != nil }) ?? info.remotes.first(where: { $0.gitHub != nil }),
              let gitHub = remote.gitHub else {
            return .localOnly
        }
        let onHost = accounts.filter { $0.host == gitHub.host }
        var keyOwners: [(file: String, owners: [AccountID])] = []
        for file in remote.identityFiles {
            guard let key = lookup.publicKey(file) else { continue }
            var owners: [AccountID] = []
            for account in onHost where await keys(of: account, lookup: lookup)?.contains(key) == true {
                owners.append(account)
            }
            keyOwners.append((file, owners))
        }
        let choice = choice(for: repository)
        let quick = Self.decide(gitHub: gitHub, choice: choice, accounts: onHost, keyOwners: keyOwners, httpsUser: remote.httpsUser, access: nil)
        guard case .unknown = quick else { return quick }
        var access: [AccountID: RepositoryAccess] = [:]
        for account in onHost {
            access[account] = await self.access(of: account, to: gitHub, lookup: lookup)
        }
        return Self.decide(gitHub: gitHub, choice: choice, accounts: onHost, keyOwners: keyOwners, httpsUser: remote.httpsUser, access: access)
    }

    /// First match wins: the user's choice; the only account holding the SSH key of the remote's host; the login in an
    /// HTTPS URL; then, with `access`, the only account that can see the repository, the only one that can push,
    /// and the owner's own account. Otherwise unknown.
    nonisolated static func decide(
        gitHub: GitHubRepository,
        choice: AccountID?,
        accounts: [AccountID],
        keyOwners: [(file: String, owners: [AccountID])],
        httpsUser: String?,
        access: [AccountID: RepositoryAccess]?
    ) -> State {
        if let choice, accounts.contains(choice) {
            return .account(choice, .chosen)
        }
        if let match = keyOwners.first(where: { $0.owners.count == 1 }) {
            return .account(match.owners[0], .sshKey(URL(fileURLWithPath: match.file).lastPathComponent))
        }
        if let user = httpsUser?.lowercased(), let account = accounts.first(where: { $0.login.lowercased() == user }) {
            return .account(account, .httpsUser)
        }
        guard let access else {
            return .unknown(gitHub)
        }
        let readers = accounts.filter { access[$0, default: RepositoryAccess.none] != RepositoryAccess.none }
        if readers.count == 1 {
            return .account(readers[0], .onlyAccess)
        }
        let pushers = readers.filter { access[$0] == .push }
        if pushers.count == 1 {
            return .account(pushers[0], .onlyPush)
        }
        if let owner = accounts.first(where: { $0.login.lowercased() == gitHub.owner.lowercased() }) {
            return .account(owner, .owner)
        }
        return .unknown(gitHub)
    }

    /// The key body of `<identity file>.pub`, which sits next to the private key. The private key is never read.
    nonisolated public static func publicKey(forIdentityFile path: String) -> String? {
        let expanded = path.hasPrefix("~/") ? FileManager.default.homeDirectoryForCurrentUser.appending(path: String(path.dropFirst(2))).path : path
        guard let text = try? String(contentsOfFile: expanded + ".pub", encoding: .utf8) else { return nil }
        let fields = text.split(whereSeparator: \.isWhitespace)
        return fields.count >= 2 ? String(fields[1]) : nil
    }

    private func keys(of account: AccountID, lookup: Lookup) async -> Set<String>? {
        let task = keys[account] ?? Task { await lookup.keys(account) }
        keys[account] = task
        let fetched = await task.value
        if fetched == nil, keys[account] == task {
            keys[account] = nil
        }
        return fetched
    }

    private func access(of account: AccountID, to repository: GitHubRepository, lookup: Lookup) async -> RepositoryAccess {
        let key = "\(account.storageKey)|\(repository.host)/\(repository.fullName.lowercased())"
        let task = access[key] ?? Task { await lookup.access(account, repository) }
        access[key] = task
        guard let fetched = await task.value else {
            if access[key] == task {
                access[key] = nil
            }
            return RepositoryAccess.none
        }
        return fetched
    }
}

/// A sidebar group of linked repositories.
public struct RepositoryGroup: Identifiable, Equatable, Sendable {
    public enum Kind: Hashable, Sendable {
        case account(AccountID)
        /// GitHub repositories no signed-in account could be matched to.
        case other
        case localOnly
        /// Not worked out yet.
        case pending
    }

    public var kind: Kind
    public var repositories: [Repository]
    public var id: Kind { kind }
}

/// Where a repository can be dropped in the sidebar (CR-07).
public enum RepositoryDropTarget: Hashable, Sendable {
    case pinned
    case group(RepositoryGroup.Kind)
}

extension RepositoryGroup.Kind {
    /// How a folded group is saved (CR-05).
    var storageKey: String {
        switch self {
        case .account(let account): "account:\(account.storageKey)"
        case .other: "other"
        case .localOnly: "local"
        case .pending: "pending"
        }
    }
}
