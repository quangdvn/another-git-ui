import Foundation
import GHAuth
import GitHubAPI
import Shell
import Synchronization
import Testing
@testable import AppState

final class MemoryFiles: FileStore {
    private let files = Mutex<[String: Data]>([:])

    func read(_ name: String, for account: AccountID) -> Data? {
        files.withLock { $0["\(account.storageKey)/\(name)"] }
    }

    func write(_ data: Data, _ name: String, for account: AccountID) async throws {
        files.withLock { $0["\(account.storageKey)/\(name)"] = data }
    }
}

func pullRequest(_ id: String) -> PullRequestSummary {
    PullRequestSummary(
        id: id, number: 1, title: id, url: URL(string: "https://github.com/octo-org/app/pull/1")!, isDraft: false,
        updatedAt: Date(timeIntervalSince1970: 1_000), repository: "octo-org/app", author: "octo", authorAvatarURL: nil,
        reviewDecision: nil, checkState: nil, additions: 1, deletions: 1, commentCount: 0
    )
}

@MainActor
@Suite struct InboxStoreTests {
    let account = AccountID(host: "github.com", login: "octo-one")
    let cached = Inbox(sections: [.reviewRequested: .init(totalCount: 1, pullRequests: [pullRequest("PR_old")])], fetchedAt: Date(timeIntervalSince1970: 1_000))
    let fresh = Inbox(sections: [.reviewRequested: .init(totalCount: 2, pullRequests: [pullRequest("PR_a"), pullRequest("PR_b")])], fetchedAt: Date(timeIntervalSince1970: 2_000))

    func filesWithSnapshot() async throws -> MemoryFiles {
        let files = MemoryFiles()
        try await files.write(InboxStore.encoder.encode(cached), InboxStore.fileName, for: account)
        return files
    }

    @Test func showsTheSnapshotThenRefreshesAndSavesIt() async throws {
        let files = try await filesWithSnapshot()
        let fresh = fresh
        let store = InboxStore(account: account, files: files) { InboxResult(inbox: fresh, cost: 1, remaining: 4999) }

        store.showSnapshot()
        #expect(store.inbox == cached)
        await store.refresh()
        #expect(store.inbox == fresh)
        #expect(store.banner == nil)
        let saved = try #require(files.read(InboxStore.fileName, for: account))
        #expect(try InboxStore.decoder.decode(Inbox.self, from: saved) == fresh)
    }

    @Test func unauthorizedKeepsTheSnapshotAndAsksToSignInAgain() async throws {
        let store = InboxStore(account: account, files: try await filesWithSnapshot()) { throw GitHubError.unauthorized }
        store.showSnapshot()
        await store.refresh()
        #expect(store.inbox == cached)
        #expect(store.banner == .signInAgain(account))
    }

    @Test func ssoProblemsBecomeBanners() async {
        let url = URL(string: "https://github.com/orgs/acme/sso?authorization_request=abc")!
        let blocked = InboxStore(account: account, files: MemoryFiles()) { throw GitHubError.ssoRequired(url) }
        await blocked.refresh()
        #expect(blocked.banner == .ssoRequired(url))

        let fresh = fresh
        let partial = InboxStore(account: account, files: MemoryFiles()) {
            InboxResult(inbox: fresh, cost: 1, remaining: 4999, ssoPartialOrganizations: ["111", "222"])
        }
        await partial.refresh()
        #expect(partial.inbox == fresh)
        #expect(partial.banner == .partialResults(organizations: 2))
    }

    /// BF-14: while the app is active the selected inbox refreshes every five minutes, so its checks and review states
    /// keep up; an inactive app skips its turn.
    @Test func refreshesEveryFiveMinutesWhileTheAppIsActive() async throws {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.InboxStore.\(#function.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(account.storageKey, forKey: SettingsKey.selectedAccount)
        let runner = FakeCommandRunner { command in
            command.arguments.starts(with: ["auth", "token"]) ? .exited(0, stdout: "gho_TEST\n") : .exited(1)
        }
        let transport = FakeHTTPTransport {
            HTTPURLResponse.reply(200, #"{"data":{"search":{"issueCount":0,"nodes":[]},"rateLimit":{"cost":1,"remaining":4999}}}"#, to: $0)
        }
        let isActive = Mutex(true)
        // Each sleep says how long it is, then lasts until the test lets that time pass.
        let (sleeps, sleeping) = AsyncStream.makeStream(of: Duration.self)
        let (passes, pass) = AsyncStream.makeStream(of: Void.self)
        let model = AppModel(
            runner: runner, setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner), files: MemoryFiles(),
            notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults, isAppActive: { isActive.withLock { $0 } },
            sleep: { duration in
                sleeping.yield(duration)
                for await _ in passes { return }
                throw CancellationError()
            }
        ) { transport }
        var naps = sleeps.makeAsyncIterator()
        let loop = Task { await model.refreshInboxPeriodically() }
        defer { loop.cancel() }

        #expect(await naps.next() == .seconds(5 * 60))
        #expect(transport.requests.isEmpty)
        pass.yield()
        // The next sleep starts once the refresh is done: one search per section.
        #expect(await naps.next() != nil)
        #expect(transport.requests.count == InboxSection.allCases.count)

        isActive.withLock { $0 = false }
        pass.yield()
        #expect(await naps.next() != nil)
        #expect(transport.requests.count == InboxSection.allCases.count)
    }
}

@MainActor
@Suite struct AccountsStoreTests {
    /// One suite per test, emptied first, so test runs don't pile up files in ~/Library/Preferences.
    static func defaults(_ test: String) throws -> UserDefaults {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.AccountsStore.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func selectionSurvivesARelaunchAndFallsBackToGhsActiveAccount() throws {
        let defaults = try Self.defaults(#function)
        func account(_ login: String, active: Bool = false, status: GhAccount.Status = .ok) -> GhAccount {
            GhAccount(id: AccountID(host: "github.com", login: login), isActive: active, status: status, tokenSource: "keyring", scopes: [], gitProtocol: "ssh")
        }
        let report = SetupReport(accounts: [account("octo-one"), account("octo-two", active: true), account("octo-bad", status: .failed("401"))])

        let first = AccountsStore(defaults: defaults)
        first.update(from: report)
        #expect(first.accounts.map(\.login) == ["octo-one", "octo-two"])
        #expect(first.selection?.login == "octo-two")

        first.select(AccountID(host: "github.com", login: "octo-one"))
        let relaunched = AccountsStore(defaults: defaults)
        #expect(relaunched.selection?.login == "octo-one")
    }

    @Test func diskStoreKeepsEachAccountsFilesApart() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "agui-files-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DiskFileStore(root: root)
        let account = AccountID(host: "github.com", login: "octo-one")

        try await store.write(Data("{}".utf8), "inbox.json", for: account)
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "github.com/octo-one/inbox.json").path))
        #expect(store.read("inbox.json", for: account) == Data("{}".utf8))
        #expect(store.read("inbox.json", for: AccountID(host: "github.com", login: "octo-two")) == nil)
    }
}
