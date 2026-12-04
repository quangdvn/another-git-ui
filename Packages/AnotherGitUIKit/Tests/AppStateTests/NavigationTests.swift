import Foundation
import GHAuth
import GitEngine
import GitHubAPI
import Shell
import Testing
@testable import AppState

/// CR-16: the app reopens where it was when it quit.
@MainActor
@Suite struct NavigationTests {
    static let tool = Repository(path: "/repos/tool")

    func defaults(_ test: String) throws -> UserDefaults {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.Navigation.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func reopened(_ defaults: UserDefaults, repositories: [Repository] = [tool]) -> Navigation {
        let navigation = Navigation()
        navigation.restore(from: defaults, repositories: repositories)
        return navigation
    }

    @Test func reopensOnAnInboxSectionWithEachSectionsPullRequest() throws {
        let defaults = try defaults(#function)
        let first = reopened(defaults)
        #expect(first.sidebar == .upNext, "Up Next when nothing was saved (M9)")
        first.pullRequests[.reviewRequested] = "PR_1"
        first.show("PR_2", in: .authored)

        let next = reopened(defaults)
        #expect(next.sidebar == .inbox(.authored))
        #expect(next.pullRequests == [.reviewRequested: "PR_1", .authored: "PR_2"])
    }

    @Test func reopensOnARepositoryWhileItsLinked() throws {
        let defaults = try defaults(#function)
        reopened(defaults).sidebar = .repository(Self.tool)
        defaults.set(try JSONEncoder().encode([Self.tool]), forKey: SettingsKey.repositories)

        let runner = FakeCommandRunner { _ in .exited(1) }
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner), files: MemoryFiles(),
                             notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults) { FakeHTTPTransport { HTTPURLResponse.reply(500, "{}", to: $0) } }
        #expect(model.navigation.sidebar == .repository(Self.tool))

        #expect(reopened(defaults, repositories: []).sidebar == .upNext, "no longer linked")
    }

    @Test func reopensOnUpNextWithItsPullRequest() throws {
        let defaults = try defaults(#function)
        let first = reopened(defaults)
        first.show("PR_1", in: .authored)
        first.sidebar = .upNext
        first.upNextPullRequest = "PR_2"

        let next = reopened(defaults)
        #expect(next.sidebar == .upNext)
        #expect(next.upNextPullRequest == "PR_2")
        #expect(next.pullRequests == [.authored: "PR_1"], "Up Next's selection isn't taken for a section's")
    }

    @Test func setupAndLinkedPullRequestsKeepThePlaceBeforeThem() throws {
        let defaults = try defaults(#function)
        let first = reopened(defaults)
        first.sidebar = .repository(Self.tool)
        first.sidebar = .setup
        first.sidebar = .pullRequest(CommandPaletteTests.pullRequest("PR_5", "Tidy", repository: "eng/app", number: 5))

        #expect(reopened(defaults).sidebar == .repository(Self.tool))
    }
}
