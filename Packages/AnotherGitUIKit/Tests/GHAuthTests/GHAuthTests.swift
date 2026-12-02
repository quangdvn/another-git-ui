import Foundation
import Shell
import Testing
@testable import GHAuth

/// Shapes recorded from `gh auth status --json hosts` (gh 2.106.0), with fake logins.
enum Fixture {
    static let multipleAccounts = #"""
    {"hosts":{
      "ghe.example.com":[{"state":"timeout","active":true,"host":"ghe.example.com","login":"octo-ent","tokenSource":"keyring","scopes":"repo","gitProtocol":"https"}],
      "github.com":[
        {"state":"success","active":true,"host":"github.com","login":"octo-one","tokenSource":"keyring","scopes":"admin:public_key, gist, read:org, repo","gitProtocol":"ssh"},
        {"state":"error","error":"HTTP 401: Bad credentials (https://api.github.com/)","active":false,"host":"github.com","login":"octo-two","tokenSource":"/tmp/gh/hosts.yml","gitProtocol":"https"}
      ]}}
    """#
    static let noAccounts = #"{"hosts":{}}"#
}

@Suite struct GhAccountTests {
    @Test func decodesEveryHostAndState() throws {
        let accounts = try GhAccount.decodeStatus(Data(Fixture.multipleAccounts.utf8))
        #expect(accounts.map(\.id.description) == ["octo-one@github.com", "octo-two@github.com", "octo-ent@ghe.example.com"])
        #expect(accounts[0].status == .ok)
        #expect(accounts[0].isActive)
        #expect(accounts[0].scopes == ["admin:public_key", "gist", "read:org", "repo"])
        #expect(accounts[0].fixCommand == nil)
        #expect(accounts[1].status == .failed("HTTP 401: Bad credentials (https://api.github.com/)"))
        #expect(accounts[1].fixCommand == "gh auth login -h github.com")
        #expect(accounts[2].status == .timedOut)
        #expect(accounts[2].missingScopes == ["read:org"])
    }

    /// CR-05: gh lists the active account first; the app keeps a fixed order so lists don't move when it changes.
    /// BF-15: case-insensitive, with numbers in numeric order, and the same in every locale.
    @Test func listsEachHostsAccountsInAFixedOrder() throws {
        let status = #"{"hosts":{"github.com":[{"state":"success","active":true,"host":"github.com","login":"octo-two"},{"state":"success","active":false,"host":"github.com","login":"Octo-one"}]}}"#
        let accounts = try GhAccount.decodeStatus(Data(status.utf8))
        #expect(accounts.map(\.id.login) == ["Octo-one", "octo-two"])
        #expect(accounts.map(\.isActive) == [false, true])

        let numbered = #"{"hosts":{"github.com":[{"state":"success","host":"github.com","login":"octo10"},{"state":"success","host":"github.com","login":"octo2"},{"state":"success","host":"github.com","login":"Octo3"}]}}"#
        #expect(try GhAccount.decodeStatus(Data(numbered.utf8)).map(\.id.login) == ["octo2", "Octo3", "octo10"])
    }

    @Test func emptyHostsMeansNoAccounts() throws {
        #expect(try GhAccount.decodeStatus(Data(Fixture.noAccounts.utf8)).isEmpty)
    }

    @Test func missingScopesSuggestARefresh() {
        let account = GhAccount(
            id: AccountID(host: "github.com", login: "octo"), isActive: true, status: .ok,
            tokenSource: "keyring", scopes: ["gist"], gitProtocol: "ssh"
        )
        #expect(account.fixCommand == "gh auth refresh -h github.com -s repo,read:org")
    }
}

@Suite struct GhCLITests {
    @Test func runsGhWithoutInheritedTokens() async throws {
        let runner = FakeCommandRunner { _ in .exited(0, stdout: Fixture.noAccounts) }
        let gh = GhCLI(
            path: "/opt/homebrew/bin/gh", runner: runner,
            baseEnvironment: ["PATH": "/usr/bin:/bin", "GH_TOKEN": "gho_TEST", "GITHUB_TOKEN": "gho_TEST"]
        )
        _ = try await gh.accounts()

        let command = try #require(runner.commands.first)
        #expect(command.executable == "/opt/homebrew/bin/gh")
        #expect(command.arguments == ["auth", "status", "--json", "hosts"])
        #expect(command.environment["PATH"] == .some("/opt/homebrew/bin:/usr/bin:/bin"))
        #expect(command.environment["GH_PROMPT_DISABLED"] == .some("1"))
        for name in GhCLI.tokenVariables {
            #expect(command.environment[name] == .some(nil), "\(name) must be removed")
        }
    }

    /// CR-04: the only global change the app can make, and only when Settings says so.
    @Test func switchesTheActiveAccountWithExactArguments() async throws {
        let runner = FakeCommandRunner { _ in .exited(0) }
        try await GhCLI(path: "/opt/homebrew/bin/gh", runner: runner).switchAccount(host: "github.com", login: "octo-two")
        #expect(runner.commands.map(\.arguments) == [["auth", "switch", "--hostname", "github.com", "--user", "octo-two"]])
    }

    @Test func ghWithoutJSONSupportIsTooOld() async {
        let runner = FakeCommandRunner { _ in .exited(1, stderr: "unknown flag: --json\n") }
        await #expect(throws: GHAuthError.ghTooOld) {
            try await GhCLI(path: "/usr/local/bin/gh", runner: runner).accounts()
        }
    }
}

@Suite struct SetupCheckTests {
    @Test func locatesGhFromSettingsThenLoginShellThenKnownPaths() async {
        let shell = FakeCommandRunner { _ in .exited(0, stdout: "Welcome back!\n/opt/homebrew/bin/gh\n") }
        let anywhere = GhLocator(runner: shell, loginShell: "/bin/zsh", isExecutable: { _ in true })
        #expect(await anywhere.locate(override: "/custom/gh") == GhLocation(path: "/custom/gh", source: .settings))
        #expect(await anywhere.locate(override: nil) == GhLocation(path: "/opt/homebrew/bin/gh", source: .loginShell))
        #expect(shell.commands.last?.arguments == ["-lc", "command -v gh"])

        let noShell = FakeCommandRunner { _ in .exited(1) }
        let knownOnly = GhLocator(runner: noShell, loginShell: "/bin/zsh", isExecutable: { $0 == "/usr/local/bin/gh" })
        #expect(await knownOnly.locate(override: "/missing/gh") == GhLocation(path: "/usr/local/bin/gh", source: .knownPath))
    }

    @Test func reportsVersionAndAccounts() async {
        let runner = FakeCommandRunner { command in
            switch command.arguments {
            case ["--version"]: .exited(0, stdout: "gh version 2.106.0 (2026-11-25)\nhttps://github.com/cli/cli/releases/tag/v2.106.0\n")
            case ["auth", "status", "--json", "hosts"]: .exited(0, stdout: Fixture.multipleAccounts)
            default: .exited(1)
            }
        }
        let locator = GhLocator(runner: runner, loginShell: "/bin/zsh", isExecutable: { $0 == "/opt/homebrew/bin/gh" })
        let report = await SetupCheck(locator: locator, runner: runner).run(ghPathOverride: nil)
        #expect(report.gh == GhLocation(path: "/opt/homebrew/bin/gh", source: .knownPath))
        #expect(report.version == "2.106.0")
        #expect(report.accounts.count == 3)
        #expect(report.isReady)
    }

    @Test func missingGhIsReportedWithTheInstallCommand() async {
        let runner = FakeCommandRunner { _ in .exited(1) }
        let locator = GhLocator(runner: runner, loginShell: "/bin/zsh", isExecutable: { _ in false })
        let report = await SetupCheck(locator: locator, runner: runner).run(ghPathOverride: nil)
        #expect(report == SetupReport(problem: .ghNotFound))
        #expect(report.problem?.fixCommand == "brew install gh")
    }
}
