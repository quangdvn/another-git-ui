import Foundation
import GHAuth
import GitHubAPI
import Shell
import Testing
@testable import AppState

/// GHES and GHE.com: each pull request goes to its own server, with the gh account signed in there.
@MainActor
@Suite struct EnterpriseHostsTests {
    static let dotCom = AccountID(host: "github.com", login: "octo-one")
    static let ghes = AccountID(host: "git.example.com", login: "octo-ghes")
    static let gheCom = AccountID(host: "acme.ghe.com", login: "octo-acme")

    static func account(_ id: AccountID, active: Bool = false) -> GhAccount {
        GhAccount(id: id, isActive: active, status: .ok, tokenSource: "keyring", scopes: ["repo", "read:org"], gitProtocol: "https")
    }

    nonisolated static func summaryReply(host: String) -> String {
        #"""
        {"data":{"repository":{"pullRequest":{"id":"PR_5","number":5,"title":"Tidy","url":"https://\#(host)/eng/app/pull/5","isDraft":false,
         "updatedAt":"2026-11-30T10:00:00Z","repository":{"nameWithOwner":"eng/app"},"author":{"login":"octo"},"reviewDecision":null,
         "statusCheckRollup":null,"additions":1,"deletions":0,"comments":{"totalCount":0}}}}}
        """#
    }

    /// github.com's account is shown; gh is also signed in to a GHES server and to GHE.com.
    func makeModel(_ test: String) throws -> (AppModel, FakeHTTPTransport) {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.EnterpriseHosts.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(Self.dotCom.storageKey, forKey: SettingsKey.selectedAccount)
        let runner = FakeCommandRunner { command in
            guard command.arguments.starts(with: ["auth", "token", "-h"]), command.arguments.count > 3 else { return .exited(1) }
            return .exited(0, stdout: "gho_\(command.arguments[3].replacingOccurrences(of: ".", with: "_"))\n")
        }
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, Self.summaryReply(host: request.url?.host() == "api.acme.ghe.com" ? "acme.ghe.com" : "git.example.com"), to: request)
        }
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner), files: MemoryFiles(),
                             notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults, userAgent: "AnotherGitUI/9.9.9") { transport }
        model.accounts.update(from: SetupReport(accounts: [Self.account(Self.dotCom, active: true), Self.account(Self.ghes), Self.account(Self.gheCom)]))
        return (model, transport)
    }

    @Test func anAccountIsChosenByHost() throws {
        let (model, _) = try makeModel(#function)
        #expect(model.accounts.selection == Self.dotCom)
        #expect(model.accounts.account(forHost: "github.com") == Self.dotCom)
        #expect(model.accounts.account(forHost: "git.example.com") == Self.ghes)
        #expect(model.accounts.account(forHost: "other.example.com") == nil)
    }

    @Test func linksCanNameTheirHost() throws {
        let url = try #require(URL(string: "another-git-ui://pr/eng/app/5?host=GIT.example.com"))
        let link = try #require(DeepLink(url: url))
        #expect(link == .pullRequest(owner: "eng", name: "app", number: 5, host: "git.example.com"))
        #expect(link.url.absoluteString == "another-git-ui://pr/eng/app/5?host=git.example.com")
        #expect(DeepLink(url: try #require(URL(string: "another-git-ui://pr/eng/app/5?host=github.com"))) == .pullRequest(owner: "eng", name: "app", number: 5))
        for host in ["git.example.com:8443", "git.example.com/x", "localhost", "-x.example.com", "octo@git.example.com"] {
            let url = try #require(URL(string: "another-git-ui://pr/eng/app/5?host=\(host)"))
            #expect(DeepLink(url: url) == nil, "\(host)")
        }
        let onGHES = CommandPaletteTests.pullRequest("PR_5", "Tidy", repository: "eng/app", number: 5)
        #expect(DeepLink(pullRequest: onGHES) == .pullRequest(owner: "eng", name: "app", number: 5))
    }

    @Test func aPullRequestOnAnotherHostGoesToItsServerWithThatAccountsToken() async throws {
        let (model, transport) = try makeModel(#function)

        #expect(await model.open(.pullRequest(owner: "eng", name: "app", number: 5, host: "git.example.com")) == .opened)
        guard case .pullRequest(let summary) = model.navigation.sidebar else {
            Issue.record("expected the pull request page, got \(String(describing: model.navigation.sidebar))")
            return
        }
        #expect(DeepLink(pullRequest: summary) == .pullRequest(owner: "eng", name: "app", number: 5, host: "git.example.com"))
        let store = try #require(model.pullRequest(summary))
        await store.load()

        #expect(await model.open(.pullRequest(owner: "eng", name: "app", number: 5, host: "acme.ghe.com")) == .opened)

        let sent = transport.requests.map { "\($0.url?.absoluteString ?? "") \($0.value(forHTTPHeaderField: "Authorization") ?? "")" }
        // The server is asked once whether it has Copilot's review fields before its first detail query (M9).
        #expect(sent == [
            "https://git.example.com/api/graphql Bearer gho_git_example_com",
            "https://git.example.com/api/graphql Bearer gho_git_example_com",
            "https://git.example.com/api/graphql Bearer gho_git_example_com",
            "https://api.acme.ghe.com/graphql Bearer gho_acme_ghe_com",
        ])
        #expect(transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "User-Agent") == "AnotherGitUI/9.9.9" }, "the app's version (CR-14)")
    }

    @Test func aLinkToAHostWithoutAnAccountSaysHowToSignIn() async throws {
        let (model, transport) = try makeModel(#function)
        #expect(await model.open(.pullRequest(owner: "eng", name: "app", number: 5, host: "other.example.com"))
            == .failed("No gh account is signed in to other.example.com. Run `gh auth login -h other.example.com`, then check again in Setup."))
        #expect(transport.requests.isEmpty)
    }
}
