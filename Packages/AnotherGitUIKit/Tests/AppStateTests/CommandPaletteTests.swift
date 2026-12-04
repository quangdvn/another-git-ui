import Foundation
import GHAuth
import GitEngine
import GitHubAPI
import Shell
import Testing
@testable import AppState

@MainActor
@Suite struct CommandPaletteTests {
    static func pullRequest(_ id: String, _ title: String, repository: String = "octo-org/app", number: Int = 1) -> PullRequestSummary {
        PullRequestSummary(id: id, number: number, title: title, url: URL(string: "https://github.com/\(repository)/pull/\(number)")!, isDraft: false,
                           updatedAt: Date(timeIntervalSince1970: 1_000), repository: repository, author: "octo", authorAvatarURL: nil, reviewDecision: nil, checkState: nil,
                           additions: 1, deletions: 0, commentCount: 0)
    }

    /// One suite per test, emptied first, so test runs don't pile up files in ~/Library/Preferences.
    static func defaults(_ test: String) throws -> UserDefaults {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.CommandPalette.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func makeStore(_ items: [PaletteItem], recents: [String] = [], test: String = #function, defaults: UserDefaults? = nil) throws -> CommandPaletteStore {
        let defaults = try defaults ?? Self.defaults(test)
        defaults.set(recents, forKey: SettingsKey.paletteRecents)
        let store = CommandPaletteStore(defaults: defaults)
        store.open(items)
        return store
    }

    func titles(_ store: CommandPaletteStore) -> [String] {
        store.results.map(\.item.title)
    }

    @Test func wordStartsBeatALetterRunInsideAWord() throws {
        let store = try makeStore([.pullRequest(Self.pullRequest("A", "Improve error messages"), in: .reviewRequested), .command(.showSection(.authored))])
        store.query = "mpr"
        #expect(titles(store) == ["My pull requests", "Improve error messages"])
        #expect(store.results[0].titleMatches == [0, 3, 8])
        #expect(store.results[1].titleMatches == [1, 2, 3])
    }

    @Test func aMatchAtTheStartWinsThenTheShorterTitle() throws {
        let store = try makeStore([
            .pullRequest(Self.pullRequest("A", "Code review notes"), in: .reviewRequested),
            .pullRequest(Self.pullRequest("B", "Reviewer checklist"), in: .reviewRequested),
            .command(.showSection(.reviewRequested)),
        ])
        store.query = "review"
        #expect(titles(store) == ["Review requests", "Reviewer checklist", "Code review notes"])
        #expect(store.selection == "command:section-reviewRequested")
    }

    @Test func eachWordMatchesTheTitleOrTheSubtitle() throws {
        let store = try makeStore([
            .pullRequest(Self.pullRequest("A", "Fix the parser", repository: "octo-org/app", number: 42), in: .reviewRequested),
            .pullRequest(Self.pullRequest("B", "Fix the parser", repository: "octo-org/web", number: 7), in: .reviewRequested),
        ])
        store.query = "parser web"
        #expect(store.results.map(\.id) == ["pr:B"])
        #expect(store.results[0].titleMatches == Array(8...13))
        #expect(store.results[0].subtitleMatches == [9, 10, 11])
        store.query = "#42"
        #expect(store.results.map(\.id) == ["pr:A"])
    }

    /// QA F24: a query's letters can't be picked out of the middles of several words.
    @Test(arguments: [
        ("ice", "Link a local clone", false),
        ("ice", "github.com · gh's active account doesn't change", false),
        ("ice", "Notice the change", true),
        ("ice", "Iceland", true),
        ("setings", "Settings…", true),
        ("addrep", "Add Repository…", true),
        ("prs", "pull requests", true),
        ("wte", "workingTreeEdits", true),
        ("lacl", "Link a local clone", true),
        ("inkoca", "Link a local clone", false),
    ])
    func aMatchStartsWordsOrIsOneRun(query: String, text: String, matches: Bool) {
        #expect((FuzzyText(text).match(FuzzyText.fold(query)) != nil) == matches)
        #expect((FuzzyText(text).score(FuzzyText.fold(query)) != nil) == matches)
    }

    @Test func caseAndAccentsAreIgnored() throws {
        let store = try makeStore([.pullRequest(Self.pullRequest("A", "Résumé parsing"), in: .mentioned)])
        store.query = "RESUME"
        #expect(store.results.first?.titleMatches == Array(0...5))
    }

    @Test func itemsThatDontMatchAreLeftOut() throws {
        let store = try makeStore(PaletteCommand.all(accounts: [], selected: nil).map(PaletteItem.command))
        store.query = "zzz"
        #expect(store.results.isEmpty)
        #expect(store.selection == nil)
    }

    @Test func withoutAQueryTheRecentItemsComeFirst() throws {
        let items: [PaletteItem] = [
            .pullRequest(Self.pullRequest("A", "First"), in: .reviewRequested),
            .pullRequest(Self.pullRequest("B", "Second"), in: .reviewRequested),
            .repository(Repository(path: "/work/app")),
            .command(.refresh),
        ]
        let store = try makeStore(items, recents: ["repo:/work/app", "pr:gone", "pr:B"])
        #expect(store.results.map(\.id) == ["repo:/work/app", "pr:B", "pr:A", "command:refresh"])
        #expect(store.results.map(\.isRecent) == [true, true, false, false])
    }

    @Test func aRecentItemWinsATie() throws {
        let store = try makeStore([.repository(Repository(path: "/a/app")), .repository(Repository(path: "/b/app"))], recents: ["repo:/b/app"])
        store.query = "app"
        #expect(store.results.map(\.id) == ["repo:/b/app", "repo:/a/app"])
    }

    @Test func choosingSavesTheItemAsTheMostRecentOne() throws {
        let defaults = try Self.defaults(#function)
        let older = (0..<8).map { "pr:old\($0)" }
        let store = try makeStore(PaletteCommand.all(accounts: [], selected: nil).map(PaletteItem.command), recents: ["command:refresh"] + older, defaults: defaults)

        store.query = "set"
        #expect(store.choose()?.action == .command(.setup))
        store.query = "refr"
        #expect(store.choose()?.action == .command(.refresh))

        let expected = ["command:refresh", "command:setup"] + older.prefix(6)
        #expect(store.recents == expected)
        #expect(CommandPaletteStore(defaults: defaults).recents == expected)
    }

    @Test func arrowsMoveTheSelectionWithinTheResults() throws {
        let store = try makeStore(PaletteCommand.all(accounts: [], selected: nil).map(PaletteItem.command))
        let ids = store.results.map(\.id)
        #expect(store.selection == ids.first)
        store.moveSelection(by: 1)
        #expect(store.selection == ids[1])
        store.moveSelection(by: -5)
        #expect(store.selection == ids.first)
        store.moveSelection(by: 99)
        #expect(store.selection == ids.last)
    }

    @Test func theModelListsEachInboxPullRequestOnceThenRepositoriesThenCommands() async throws {
        let defaults = try Self.defaults(#function)
        let account = AccountID(host: "github.com", login: "octo-one")
        defaults.set(account.storageKey, forKey: SettingsKey.selectedAccount)
        defaults.set(try JSONEncoder().encode([Repository(path: "/work/app")]), forKey: SettingsKey.repositories)
        let shared = Self.pullRequest("PR_shared", "Shared")
        let inbox = Inbox(sections: [
            .reviewRequested: .init(totalCount: 1, pullRequests: [shared]),
            .mentioned: .init(totalCount: 2, pullRequests: [Self.pullRequest("PR_mention", "Mention"), shared]),
        ], fetchedAt: .now)
        let files = MemoryFiles()
        try await files.write(InboxStore.encoder.encode(inbox), InboxStore.fileName, for: account)
        let runner = FakeCommandRunner { _ in .exited(1) }
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner), files: files,
                             notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults) { FakeHTTPTransport { _ in throw URLError(.notConnectedToInternet) } }

        let items = model.paletteItems

        #expect(items.prefix(3).map(\.id) == ["pr:PR_shared", "pr:PR_mention", "repo:/work/app"])
        #expect(items[0].action == .pullRequest(shared, .reviewRequested))
        #expect(items.dropFirst(3).map(\.title) == ["Up Next", "Review requests", "My pull requests", "Assigned to me", "Mentions", "Add Repository…", "Refresh", "Setup", "Settings…"])
    }
}
