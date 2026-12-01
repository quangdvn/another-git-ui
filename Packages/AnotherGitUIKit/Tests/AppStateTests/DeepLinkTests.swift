import Foundation
import GHAuth
import GitEngine
import GitHubAPI
import Shell
import Testing
@testable import AppState

@MainActor
@Suite struct DeepLinkTests {
    static let account = AccountID(host: "github.com", login: "octo-one")
    nonisolated static let summaryReply = #"""
    {"data":{"repository":{"pullRequest":{"id":"PR_9","number":9,"title":"Fix the graph","url":"https://github.com/octo-org/app/pull/9",
     "isDraft":false,"updatedAt":"2026-11-30T10:00:00Z","repository":{"nameWithOwner":"octo-org/app"},"author":{"login":"octo-two","avatarUrl":null},
     "reviewDecision":null,"statusCheckRollup":null,"additions":3,"deletions":1,"comments":{"totalCount":0}}}}}
    """#

    @Test func linksToPullRequestsAndRepositoriesAreRead() throws {
        #expect(DeepLink(url: try #require(URL(string: "another-git-ui://pr/octo-org/app/42"))) == .pullRequest(owner: "octo-org", name: "app", number: 42))
        #expect(DeepLink(url: try #require(URL(string: "another-git-ui:///pr/octo-org/my.repo_1/7"))) == .pullRequest(owner: "octo-org", name: "my.repo_1", number: 7))
        #expect(DeepLink(url: try #require(URL(string: "another-git-ui://repo?path=/Users/octo/src/app%20two"))) == .repository(path: "/Users/octo/src/app two"))
        #expect(DeepLink(url: try #require(URL(string: "another-git-ui://repo?path=~/src/app"))) == .repository(path: NSHomeDirectory() + "/src/app"))
    }

    @Test func otherLinksAreRejected() throws {
        for link in [
            "https://github.com/octo-org/app/pull/42", "another-git-ui://pr/octo-org/app", "another-git-ui://pr/octo-org/app/0",
            "another-git-ui://pr/octo-org/app/42/files", "another-git-ui://pr/octo%20org/app/42", "another-git-ui://repo",
            "another-git-ui://repo?path=src/app", "another-git-ui://settings",
        ] {
            #expect(DeepLink(url: try #require(URL(string: link))) == nil, "\(link)")
        }
    }

    /// One suite per test, emptied first, so test runs don't pile up files in ~/Library/Preferences.
    func makeModel(_ test: String, signedIn: Bool = true, repositories: [Repository] = [], inbox: Inbox? = nil,
                   reply: @escaping @Sendable (URLRequest) -> (Data, HTTPURLResponse)) async throws -> (AppModel, FakeCommandRunner, FakeHTTPTransport) {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.DeepLink.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        if signedIn {
            defaults.set(Self.account.storageKey, forKey: SettingsKey.selectedAccount)
        }
        defaults.set(try JSONEncoder().encode(repositories), forKey: SettingsKey.repositories)
        let files = MemoryFiles()
        if let inbox {
            try await files.write(InboxStore.encoder.encode(inbox), InboxStore.fileName, for: Self.account)
        }
        let runner = FakeCommandRunner { command in
            command.arguments.starts(with: ["auth", "token"]) ? .exited(0, stdout: "gho_TEST\n") : .exited(1)
        }
        let transport = FakeHTTPTransport { reply($0) }
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner), files: files,
                             notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults) { transport }
        return (model, runner, transport)
    }

    @Test func aPullRequestInTheInboxIsSelectedInItsSection() async throws {
        let assigned = CommandPaletteTests.pullRequest("PR_12", "Tidy", repository: "octo-org/app", number: 12)
        let inbox = Inbox(sections: [.assigned: .init(totalCount: 1, pullRequests: [assigned])], fetchedAt: Date(timeIntervalSince1970: 1_000))
        let (model, _, transport) = try await makeModel(#function, inbox: inbox) { HTTPURLResponse.reply(500, to: $0) }

        #expect(await model.open(.pullRequest(owner: "Octo-Org", name: "App", number: 12)) == .opened)

        #expect(model.navigation.sidebar == .inbox(.assigned))
        #expect(model.navigation.pullRequests[.assigned] == "PR_12")
        #expect(transport.requests.isEmpty)
    }

    @Test func aPullRequestOutsideTheInboxIsLookedUp() async throws {
        let (model, _, transport) = try await makeModel(#function) { HTTPURLResponse.reply(200, Self.summaryReply, to: $0) }

        #expect(await model.open(.pullRequest(owner: "octo-org", name: "app", number: 9)) == .opened)

        guard case .pullRequest(let summary) = model.navigation.sidebar else {
            Issue.record("expected the pull request page, got \(String(describing: model.navigation.sidebar))")
            return
        }
        #expect(summary.id == "PR_9")
        #expect(summary.author == "octo-two")
        #expect(transport.requests.count == 1)
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer gho_TEST")
    }

    @Test func aFailedLookupSaysWhyAndStaysPut() async throws {
        let (model, _, _) = try await makeModel(#function) {
            HTTPURLResponse.reply(200, #"{"data":{"repository":null},"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a Repository with the name 'octo-org/gone'."}]}"#, to: $0)
        }
        let outcome = await model.open(.pullRequest(owner: "octo-org", name: "gone", number: 1))
        guard case .failed(let message) = outcome else {
            Issue.record("expected a failure, got \(outcome)")
            return
        }
        #expect(message.contains("octo-org/gone"))
        #expect(model.navigation.sidebar == .inbox(.reviewRequested))
    }

    @Test func withoutAnAccountThereIsNothingToLookUpWith() async throws {
        let (model, _, transport) = try await makeModel(#function, signedIn: false) { HTTPURLResponse.reply(500, to: $0) }
        #expect(await model.open(.pullRequest(owner: "octo-org", name: "app", number: 9)) == .failed("Sign in with gh first, then check again in Setup."))
        #expect(transport.requests.isEmpty)
    }

    @Test func aLinkedRepositoryOpensAndAnUnlinkedOneAsksBeforeGitRuns() async throws {
        let folder = FileManager.default.temporaryDirectory.path // /var/…, a symlink to /private/var/…
        let linked = Repository(path: Git.resolved(folder))
        let (model, runner, _) = try await makeModel(#function, repositories: [linked]) { HTTPURLResponse.reply(500, to: $0) }

        #expect(await model.open(.repository(path: folder)) == .opened)
        #expect(model.navigation.sidebar == .repository(linked))

        #expect(await model.open(.repository(path: "/tmp/agui-not-linked")) == .confirmRepository(path: "/tmp/agui-not-linked"))
        #expect(model.repositories.repositories == [linked])
        #expect(runner.commands.isEmpty)
    }
}
