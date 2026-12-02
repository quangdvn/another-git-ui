import Foundation
import GHAuth
import GitEngine
import GitHubAPI
import Shell
import Testing
@testable import AppState

@MainActor
@Suite struct CheckOutPlanTests {
    /// One suite per test, emptied first, so test runs don't pile up files in ~/Library/Preferences.
    static func defaults(_ test: String) throws -> UserDefaults {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.CheckOutPlan.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    struct SilentNotifier: ReviewRequestNotifier {
        func requestPermission() async -> Bool { false }
        func post(_ threads: [NotificationThread]) async {}
    }

    /// A linked clone at `/work/app` whose `upstream` remote is github.com/octo/app (and `origin` a fork).
    static let runner = FakeCommandRunner { command in
        let arguments = command.arguments
        guard arguments.starts(with: ["-C", "/work/app"]) else { return .exited(128) }
        if arguments.contains("--show-toplevel") {
            return .exited(0, stdout: "false\nsha1\n/work/app/.git\n/work/app\n")
        }
        if arguments.contains("symbolic-ref") {
            return .exited(0, stdout: "main\n")
        }
        if arguments.contains("--verify") {
            return .exited(0, stdout: "0123456789abcdef0123456789abcdef01234567\n")
        }
        if arguments.contains("--get-regexp") {
            return .exited(0, stdout: "remote.origin.url\nhttps://github.com/me/app.git\0remote.upstream.url\nhttps://github.com/octo/app.git\0")
        }
        return .exited(1)
    }

    static func pullRequest(_ repository: String) -> PullRequestSummary {
        PullRequestSummary(id: "PR_1", number: 7, title: "Add a graph", url: URL(string: "https://github.com/\(repository)/pull/7")!, isDraft: false, updatedAt: .now,
                           repository: repository, author: "octo", authorAvatarURL: nil, reviewDecision: nil, checkState: nil, additions: 1, deletions: 0, commentCount: 0)
    }

    @Test func aPlanUsesTheRemoteThatPointsAtThePullRequestsRepository() async throws {
        let defaults = try Self.defaults(#function)
        defaults.set(try JSONEncoder().encode([Repository(path: "/work/app")]), forKey: SettingsKey.repositories)
        let root = URL(fileURLWithPath: "/tmp/agui-worktrees")
        let model = AppModel(runner: Self.runner, setupCheck: SetupCheck(locator: GhLocator(runner: Self.runner), runner: Self.runner), files: MemoryFiles(),
                             notifier: SilentNotifier(), defaults: defaults, worktreeRoot: root) { FakeHTTPTransport { _ in throw URLError(.notConnectedToInternet) } }

        let plan = try await model.checkOutPlan(for: Self.pullRequest("octo/app"))

        #expect(plan.remote == "upstream")
        #expect(plan.directory.path == "/tmp/agui-worktrees/octo-app/pr-7")
        #expect(plan.commands == [
            "git -C /work/app fetch --no-tags upstream pull/7/head",
            "git -C /work/app worktree add --detach /tmp/agui-worktrees/octo-app/pr-7 FETCH_HEAD",
        ])
        await #expect(throws: WorktreeError.noLocalClone(repository: "someone/else")) {
            try await model.checkOutPlan(for: Self.pullRequest("someone/else"))
        }
    }
}
