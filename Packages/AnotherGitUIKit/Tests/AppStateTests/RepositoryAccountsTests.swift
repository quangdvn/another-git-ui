import Foundation
import GHAuth
import GitEngine
import GitHubAPI
import Shell
import Synchronization
import Testing
@testable import AppState

/// CR-03: each linked repository knows which gh account it belongs to.
@MainActor
@Suite struct RepositoryAccountsTests {
    nonisolated static let personal = AccountID(host: "github.com", login: "octo")
    nonisolated static let work = AccountID(host: "github.com", login: "octo-work")
    nonisolated static let managed = AccountID(host: "github.com", login: "octo_acme")
    nonisolated static let ghes = AccountID(host: "git.example.com", login: "octo")
    nonisolated static let accounts = [personal, work, managed]
    nonisolated static let repo = GitHubRepository(host: "github.com", owner: "acme", name: "tool")

    static func decide(choice: AccountID? = nil, keyOwners: [(file: String, owners: [AccountID])] = [], httpsUser: String? = nil,
                       access: [AccountID: RepositoryAccess]? = nil, repository: GitHubRepository = repo) -> RepositoryAccounts.State {
        RepositoryAccounts.decide(gitHub: repository, choice: choice, accounts: accounts, keyOwners: keyOwners, httpsUser: httpsUser, access: access)
    }

    @Test func firstMatchingRuleWins() {
        // A pin beats a matching key; a pin to an account on another host is ignored.
        #expect(Self.decide(choice: Self.work, keyOwners: [("/k/id_personal", [Self.personal])]) == .account(Self.work, .chosen))
        #expect(Self.decide(choice: Self.ghes, keyOwners: [("/k/id_personal", [Self.personal])]) == .account(Self.personal, .sshKey("id_personal")))
        // The first identity file whose key is on exactly one account; a key on no account is skipped.
        #expect(Self.decide(keyOwners: [("/k/id_rsa", []), ("~/.ssh/id_work", [Self.work])]) == .account(Self.work, .sshKey("id_work")))
        #expect(Self.decide(httpsUser: "OCTO_acme") == .account(Self.managed, .httpsUser))
        // Without access answers, nothing else decides.
        #expect(Self.decide() == .unknown(Self.repo))
    }

    @Test func accessDecidesWhenKeysDont() {
        #expect(Self.decide(access: [Self.work: .read]) == .account(Self.work, .onlyAccess))
        #expect(Self.decide(access: [Self.personal: .none, Self.work: .read, Self.managed: .none]) == .account(Self.work, .onlyAccess))
        #expect(Self.decide(access: [Self.personal: .read, Self.work: .push, Self.managed: .read]) == .account(Self.work, .onlyPush))
        // A public repository everyone can read, owned by one of the accounts.
        let own = GitHubRepository(host: "github.com", owner: "Octo", name: "tool")
        #expect(Self.decide(access: [Self.personal: .push, Self.work: .read], repository: own) == .account(Self.personal, .onlyPush))
        #expect(Self.decide(access: [Self.personal: .read, Self.work: .read], repository: own) == .account(Self.personal, .owner))
        // Readable by all, owned by none of them: unknown.
        #expect(Self.decide(access: [Self.personal: .read, Self.work: .read, Self.managed: .read]) == .unknown(Self.repo))
    }

    nonisolated static func info(_ remotes: [Remote]) -> RepositoryInfo {
        RepositoryInfo(repository: Repository(path: "/repos/tool"), objectFormat: "sha1", head: .branch("main"), remotes: remotes)
    }

    @Test func detectsFromTheRemotesKeyWithoutAskingAboutAccess() async {
        let probes = Mutex(0)
        let remote = Remote(name: "origin", gitHub: Self.repo, identityFiles: ["~/.ssh/id_rsa", "~/.ssh/id_work"])
        let lookup = RepositoryAccounts.Lookup(
            inspect: { _ in Self.info([remote]) },
            keys: { $0 == Self.work ? ["AAAAwork"] : ["AAAAother-\($0.login)"] },
            access: { _, _ in probes.withLock { $0 += 1 }; return .read },
            publicKey: { $0.hasSuffix("id_work") ? "AAAAwork" : nil }
        )
        let store = RepositoryAccounts(defaults: Self.defaults(#function))
        let repository = Repository(path: "/repos/tool")
        await store.refresh([repository], accounts: Self.accounts, lookup: lookup)
        #expect(store.states[repository] == .account(Self.work, .sshKey("id_work")))
        #expect(probes.withLock { $0 } == 0)

        // A clone with no GitHub remote is local only.
        let local = Repository(path: "/repos/notes")
        await store.refresh([local], accounts: Self.accounts, lookup: RepositoryAccounts.Lookup(inspect: { _ in Self.info([Remote(name: "origin", gitHub: nil)]) }, keys: { _ in [] }, access: { _, _ in RepositoryAccess.none }))
        #expect(store.states[local] == .localOnly)
    }

    @Test func readsOnlyThePublicKeyNextToAnIdentityFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "agui-keys-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExample octo@mac\n".write(to: folder.appending(path: "id_test.pub"), atomically: true, encoding: .utf8)
        #expect(RepositoryAccounts.publicKey(forIdentityFile: folder.appending(path: "id_test").path) == "AAAAC3NzaC1lZDI1NTE5AAAAIExample")
        #expect(RepositoryAccounts.publicKey(forIdentityFile: folder.appending(path: "id_missing").path) == nil)
    }

    static func defaults(_ test: String) -> UserDefaults {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.RepositoryAccounts.\(test.prefix { $0 != "(" })"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// A repository only the work account can see uses that account's token, while the personal account is shown.
    @Test func lookupsUseTheRepositorysOwnAccount() async throws {
        let defaults = Self.defaults(#function)
        defaults.set(Self.personal.storageKey, forKey: SettingsKey.selectedAccount)
        let runner = FakeCommandRunner { command in
            guard command.arguments.starts(with: ["auth", "token", "-h"]), command.arguments.count > 5 else { return .exited(1) }
            return .exited(0, stdout: "gho_\(command.arguments[5])\n")
        }
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(200, "{}", to: $0) }
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner), files: MemoryFiles(),
                             notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults) { transport }
        model.accounts.update(from: SetupReport(accounts: Self.accounts.map {
            GhAccount(id: $0, isActive: $0 == Self.personal, status: .ok, tokenSource: "keyring", scopes: ["repo", "read:org"], gitProtocol: "ssh")
        }))
        let workRepo = Repository(path: "/repos/tool")
        let other = Repository(path: "/repos/oss")
        let lookup = RepositoryAccounts.Lookup(
            inspect: { $0 == workRepo ? Self.info([Remote(name: "origin", gitHub: Self.repo)]) : Self.info([Remote(name: "origin", gitHub: GitHubRepository(host: "github.com", owner: "public", name: "oss"))]) },
            keys: { _ in [] },
            access: { account, repository in repository.owner == "acme" ? (account == Self.work ? .push : RepositoryAccess.none) : .read }
        )
        await model.repositoryAccounts.refresh([workRepo, other], accounts: Self.accounts, lookup: lookup)
        // Accounts that can't see it don't count: work is the only reader, not just the only pusher.
        #expect(model.repositoryAccounts.states[workRepo] == .account(Self.work, .onlyAccess))
        #expect(model.repositoryAccounts.states[other] == .unknown(GitHubRepository(host: "github.com", owner: "public", name: "oss")))

        let client = try #require(model.client(for: workRepo, host: "github.com"))
        _ = try await client.get("/user")
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer gho_octo-work")
        let fallback = try #require(model.client(for: other, host: "github.com"))
        _ = try await fallback.get("/user")
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer gho_octo")
    }

    /// A model whose repositories were detected: mine (octo's), theirs (octo-work's), oss (another owner's, so Other
    /// GitHub) and notes (no remote, so Local only), in that saved order. The caller removes `folder`.
    func detectedModel(_ test: String) async throws -> (model: AppModel, byName: [String: Repository], folder: URL) {
        let defaults = Self.defaults(test)
        defaults.set(Self.work.storageKey, forKey: SettingsKey.selectedAccount)
        let runner = FakeCommandRunner { _ in .exited(1) }
        let folder = FileManager.default.temporaryDirectory.appending(path: "agui-groups-\(UUID().uuidString)", directoryHint: .isDirectory)
        var repositories: [Repository] = []
        for name in ["mine", "theirs", "notes", "oss"] {
            let url = folder.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            repositories.append(Repository(path: url.path))
        }
        defaults.set(try JSONEncoder().encode(repositories), forKey: SettingsKey.repositories)
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner), files: MemoryFiles(),
                             notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults) { FakeHTTPTransport { HTTPURLResponse.reply(500, "{}", to: $0) } }
        model.accounts.update(from: SetupReport(accounts: Self.accounts.map {
            GhAccount(id: $0, isActive: false, status: .ok, tokenSource: "keyring", scopes: ["repo", "read:org"], gitProtocol: "ssh")
        }))
        #expect(model.repositoryGroups.map(\.kind) == [.pending])
        await model.repositoryAccounts.refresh(repositories, accounts: Self.accounts, lookup: RepositoryAccounts.Lookup(
            inspect: { repository in
                switch repository.name {
                case "mine": Self.info([Remote(name: "origin", gitHub: GitHubRepository(host: "github.com", owner: "octo", name: "mine"))])
                case "theirs": Self.info([Remote(name: "origin", gitHub: GitHubRepository(host: "github.com", owner: "octo-work", name: "theirs"))])
                case "oss": Self.info([Remote(name: "origin", gitHub: GitHubRepository(host: "github.com", owner: "apache", name: "oss"))])
                default: Self.info([])
                }
            },
            keys: { _ in [] },
            access: { _, _ in .read }
        ))
        return (model, Dictionary(uniqueKeysWithValues: repositories.map { ($0.name, $0) }), folder)
    }

    /// CR-05: the groups follow the accounts' fixed order, whichever account is shown.
    @Test func sidebarGroupsKeepTheirOrderWhenTheShownAccountChanges() async throws {
        let (reloaded, byName, folder) = try await detectedModel(#function)
        defer { try? FileManager.default.removeItem(at: folder) }
        let order: [RepositoryGroup.Kind] = [.account(Self.personal), .account(Self.work), .other, .localOnly]
        #expect(reloaded.repositoryGroups.map(\.kind) == order)
        #expect(reloaded.repositoryGroups.first?.repositories == [try #require(byName["mine"])])
        reloaded.accounts.select(Self.personal)
        #expect(reloaded.repositoryGroups.map(\.kind) == order)
        reloaded.accounts.select(Self.work)
        #expect(reloaded.repositoryGroups.map(\.kind) == order)

        // CR-06: a pinned repository leaves its group, and a group left empty goes away.
        reloaded.repositories.setPinned(true, try #require(byName["mine"]))
        #expect(reloaded.repositoryGroups.map(\.kind) == [.account(Self.work), .other, .localOnly])
        #expect(reloaded.repositories.pinned == [try #require(byName["mine"])])
    }

    /// CR-07: dragging reorders, pins and unpins, and a move into another account's group chooses that account. Drops
    /// that wouldn't say which account to use are refused.
    @Test func draggingRepositoriesReordersPinsAndChoosesAccounts() async throws {
        let (model, byName, folder) = try await detectedModel(#function)
        defer { try? FileManager.default.removeItem(at: folder) }
        let mine = try #require(byName["mine"]), notes = try #require(byName["notes"]), oss = try #require(byName["oss"])

        #expect(model.canMove(mine, to: .group(.account(Self.work))))
        #expect(model.canMove(oss, to: .group(.account(Self.work))))
        #expect(model.canMove(mine, to: .group(.account(Self.personal))))
        #expect(model.canMove(notes, to: .pinned))
        #expect(!model.canMove(notes, to: .group(.account(Self.personal))))
        #expect(!model.canMove(mine, to: .group(.account(Self.ghes))))
        #expect(!model.canMove(mine, to: .group(.other)))
        #expect(!model.canMove(oss, to: .group(.localOnly)))

        await model.move(oss, to: .group(.account(Self.work)), at: 0)
        #expect(model.repositoryAccounts.choice(for: oss) == Self.work)
        #expect(model.repositories.repositories.map(\.name) == ["mine", "oss", "theirs", "notes"])

        await model.move(mine, to: .pinned, at: 0)
        await model.move(notes, to: .pinned, at: 0)
        #expect(model.repositories.pinned == [notes, mine])
        await model.move(mine, to: .pinned, at: 0)
        #expect(model.repositories.pinned == [mine, notes])
        await model.move(notes, to: .group(.account(Self.personal)), at: 0)
        #expect(model.repositories.pinned == [mine, notes])
        await model.move(mine, to: .group(.account(Self.personal)), at: 0)
        #expect(model.repositories.pinned == [notes])
    }

    /// BF-18: the repositories are worked out at the same time, and share each account's keys request.
    @Test func repositoriesAreWorkedOutTogetherSharingLookups() async {
        let keyRequests = Mutex(0)
        let inspecting = Mutex((now: 0, peak: 0))
        let remote = Remote(name: "origin", gitHub: Self.repo, identityFiles: ["~/.ssh/id_work"])
        let lookup = RepositoryAccounts.Lookup(
            inspect: { _ in
                inspecting.withLock { $0.now += 1; $0.peak = max($0.peak, $0.now) }
                try? await Task.sleep(for: .milliseconds(20))
                inspecting.withLock { $0.now -= 1 }
                return Self.info([remote])
            },
            keys: { account in
                keyRequests.withLock { $0 += 1 }
                try? await Task.sleep(for: .milliseconds(20))
                return account == Self.work ? ["AAAAwork"] : []
            },
            access: { _, _ in .read },
            publicKey: { _ in "AAAAwork" }
        )
        let store = RepositoryAccounts(defaults: Self.defaults(#function))
        let repositories = (1...6).map { Repository(path: "/repos/tool-\($0)") }
        await store.refresh(repositories, accounts: Self.accounts, lookup: lookup)
        #expect(repositories.allSatisfy { store.states[$0] == .account(Self.work, .sshKey("id_work")) })
        #expect(inspecting.withLock { $0.peak } > 1)
        #expect(keyRequests.withLock { $0 } == Self.accounts.count)
    }

    /// A model with one linked repository that isn't on disk, so it's worked out at once as local only. `accounts` are
    /// signed in; `inbox` answers GitHub.
    func launchingModel(_ test: String, accounts: [AccountID] = RepositoryAccountsTests.accounts, sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
                        inbox: @escaping FakeHTTPTransport.Handler = { HTTPURLResponse.reply(500, "{}", to: $0) }) -> AppModel {
        let defaults = Self.defaults(test)
        defaults.set(try? JSONEncoder().encode([Repository(path: "/repos/gone")]), forKey: SettingsKey.repositories)
        let runner = FakeCommandRunner { command in
            switch command.arguments {
            case ["--version"]:
                .exited(0, stdout: "gh version 2.106.0 (2026-11-25)\n")
            case ["auth", "status", "--json", "hosts"]:
                .exited(0, stdout: #"{"hosts":{"github.com":["# + accounts.map { #"{"state":"success","active":false,"host":"github.com","login":"\#($0.login)","tokenSource":"keyring","scopes":"repo, read:org","gitProtocol":"ssh"}"# }.joined(separator: ",") + "]}}")
            case let arguments where arguments.starts(with: ["auth", "token"]):
                .exited(0, stdout: "gho_test\n")
            default:
                .exited(1)
            }
        }
        let locator = GhLocator(runner: runner, loginShell: "/bin/zsh", isExecutable: { $0 == "/opt/homebrew/bin/gh" })
        let transport = FakeHTTPTransport(inbox)
        return AppModel(runner: runner, setupCheck: SetupCheck(locator: locator, runner: runner), files: MemoryFiles(),
                        notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults, sleep: sleep) { transport }
    }

    /// BF-18: at launch the sidebar waits for the first full pass, which doesn't wait for the inbox to refresh.
    @Test func theSidebarWaitsForTheFirstPassAndNotForTheInbox() async throws {
        let isOpen = Mutex(false)
        let model = launchingModel(#function, inbox: { request in
            while !isOpen.withLock({ $0 }) {
                try await Task.sleep(for: .milliseconds(5))
            }
            return HTTPURLResponse.reply(500, "{}", to: request)
        })
        #expect(model.isGroupingRepositories)
        await model.refreshRepositoryAccounts([Repository(path: "/repos/gone")])
        #expect(model.isGroupingRepositories, "only a full pass ends the wait")

        let checked = Mutex(false)
        let checking = Task {
            await model.check()
            checked.withLock { $0 = true }
        }
        for _ in 0..<300 where model.isGroupingRepositories {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!model.isGroupingRepositories)
        #expect(model.repositoryGroups.map(\.kind) == [.localOnly])
        #expect(!checked.withLock { $0 }, "the inbox is still refreshing")
        isOpen.withLock { $0 = true }
        await checking.value
    }

    /// BF-18: the wait also ends when gh has no account, and after the time limit while the pass hangs.
    @Test func theSidebarNeverWaitsForever() async {
        let noAccount = launchingModel(#function, accounts: [])
        await noAccount.check()
        #expect(!noAccount.isGroupingRepositories)

        let hanging = launchingModel(#function)
        #expect(hanging.isGroupingRepositories)
        await hanging.stopGroupingAfterTimeLimit()
        #expect(!hanging.isGroupingRepositories)
        #expect(hanging.repositoryGroups.map(\.kind) == [.pending])
    }
}
