import Foundation
import GHAuth
import GitHubAPI
import Shell
import Synchronization
import Testing
@testable import AppState

/// CR-04: picking an account switches gh's active account only when Settings ▸ Accounts says so.
@MainActor
@Suite struct AccountSwitchTests {
    static let active = AccountID(host: "github.com", login: "octo-one")
    static let other = AccountID(host: "github.com", login: "octo-two")

    /// The model after a real setup check against a fake gh, whose `auth status` follows its last `auth switch`.
    func makeModel(_ test: String, switching: Bool, switchFails: Bool = false) async throws -> (AppModel, FakeCommandRunner) {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.AccountSwitch.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(Self.active.storageKey, forKey: SettingsKey.selectedAccount)
        defaults.set(switching, forKey: SettingsKey.switchGhAccount)
        let logins = [Self.active.login, Self.other.login]
        let ghActive = Mutex(logins[0])
        let runner = FakeCommandRunner { command in
            switch command.arguments {
            case ["--version"]:
                return .exited(0, stdout: "gh version 2.106.0 (2026-11-25)\n")
            case ["auth", "status", "--json", "hosts"]:
                let entries = logins.map { login in
                    #"{"state":"success","active":\#(ghActive.withLock { $0 } == login),"host":"github.com","login":"\#(login)","tokenSource":"keyring","scopes":"repo, read:org","gitProtocol":"ssh"}"#
                }
                return .exited(0, stdout: #"{"hosts":{"github.com":[\#(entries.joined(separator: ","))]}}"#)
            case let arguments where arguments.starts(with: ["auth", "switch"]):
                if switchFails {
                    return .exited(1, stderr: "not logged in to github.com account octo-two\n")
                }
                ghActive.withLock { $0 = arguments.last ?? "" }
                return .exited(0)
            default:
                return .exited(1)
            }
        }
        let locator = GhLocator(runner: runner, loginShell: "/bin/zsh", isExecutable: { $0 == "/opt/homebrew/bin/gh" })
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: locator, runner: runner), files: MemoryFiles(),
                             notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults) { FakeHTTPTransport { HTTPURLResponse.reply(500, "{}", to: $0) } }
        await model.check()
        return (model, runner)
    }

    /// Whom the toolbar menu and Setup name as gh's active account.
    static func shownActive(_ model: AppModel) -> (menu: [String], setup: [String]) {
        (model.accounts.accounts.filter(\.isActive).map(\.id.login), model.setup.report?.accounts.filter(\.isActive).map(\.id.login) ?? [])
    }

    static func switches(_ runner: FakeCommandRunner) -> [[String]] {
        runner.commands.map(\.arguments).filter { $0.starts(with: ["auth", "switch"]) }
    }

    @Test func offByDefaultOnlyTheAppChanges() async throws {
        let (model, runner) = try await makeModel(#function, switching: false)
        await model.select(Self.other)
        #expect(model.accounts.selection == Self.other)
        #expect(Self.switches(runner).isEmpty)
    }

    @Test func whenOnGhSwitchesToo() async throws {
        let (model, runner) = try await makeModel(#function, switching: true)
        #expect(Self.shownActive(model) == (["octo-one"], ["octo-one"]))
        await model.select(Self.other)
        #expect(Self.switches(runner) == [["auth", "switch", "--hostname", "github.com", "--user", "octo-two"]])
        #expect(model.accountSwitchError == nil)
        // BF-06: the toolbar menu and Setup show the switch at once.
        #expect(Self.shownActive(model) == (["octo-two"], ["octo-two"]))
        // gh's active account is already the one picked: nothing to switch.
        await model.select(Self.other)
        #expect(Self.switches(runner).count == 1)
        // Back to the first account: gh follows. Before BF-06 nothing ran, leaving gh on octo-two.
        await model.select(Self.active)
        #expect(Self.switches(runner).last == ["auth", "switch", "--hostname", "github.com", "--user", "octo-one"])
        #expect(Self.shownActive(model) == (["octo-one"], ["octo-one"]))
    }

    @Test func aFailedSwitchKeepsThePickedAccountAndSaysWhy() async throws {
        let (model, _) = try await makeModel(#function, switching: true, switchFails: true)
        await model.select(Self.other)
        #expect(model.accounts.selection == Self.other)
        #expect(model.accountSwitchError?.contains("not logged in to github.com account octo-two") == true)
        #expect(Self.shownActive(model) == (["octo-one"], ["octo-one"]))
        model.clearAccountSwitchError()
        #expect(model.accountSwitchError == nil)
    }
}
