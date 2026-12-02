import Foundation
import GHAuth
import GitHubAPI
import Shell
import Testing
@testable import AppState

/// CR-04: picking an account switches gh's active account only when Settings ▸ Accounts says so.
@MainActor
@Suite struct AccountSwitchTests {
    static let active = AccountID(host: "github.com", login: "octo-one")
    static let other = AccountID(host: "github.com", login: "octo-two")

    func makeModel(_ test: String, switching: Bool, switchFails: Bool = false) throws -> (AppModel, FakeCommandRunner) {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.AccountSwitch.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(Self.active.storageKey, forKey: SettingsKey.selectedAccount)
        defaults.set(switching, forKey: SettingsKey.switchGhAccount)
        let runner = FakeCommandRunner { command in
            if command.arguments.starts(with: ["auth", "switch"]) {
                return switchFails ? .exited(1, stderr: "not logged in to github.com account octo-two\n") : .exited(0)
            }
            return .exited(1)
        }
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner), files: MemoryFiles(),
                             notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults) { FakeHTTPTransport { HTTPURLResponse.reply(500, "{}", to: $0) } }
        model.accounts.update(from: SetupReport(accounts: [
            GhAccount(id: Self.active, isActive: true, status: .ok, tokenSource: "keyring", scopes: ["repo", "read:org"], gitProtocol: "ssh"),
            GhAccount(id: Self.other, isActive: false, status: .ok, tokenSource: "keyring", scopes: ["repo", "read:org"], gitProtocol: "ssh"),
        ]))
        return (model, runner)
    }

    static func switches(_ runner: FakeCommandRunner) -> [[String]] {
        runner.commands.map(\.arguments).filter { $0.starts(with: ["auth", "switch"]) }
    }

    @Test func offByDefaultOnlyTheAppChanges() async throws {
        let (model, runner) = try makeModel(#function, switching: false)
        await model.select(Self.other)
        #expect(model.accounts.selection == Self.other)
        #expect(Self.switches(runner).isEmpty)
    }

    @Test func whenOnGhSwitchesToo() async throws {
        let (model, runner) = try makeModel(#function, switching: true)
        await model.select(Self.other)
        #expect(Self.switches(runner) == [["auth", "switch", "--hostname", "github.com", "--user", "octo-two"]])
        #expect(model.accountSwitchError == nil)
        // gh's active account is already the one picked: nothing to switch.
        await model.select(Self.active)
        #expect(Self.switches(runner).count == 1)
    }

    @Test func aFailedSwitchKeepsThePickedAccountAndSaysWhy() async throws {
        let (model, _) = try makeModel(#function, switching: true, switchFails: true)
        await model.select(Self.other)
        #expect(model.accounts.selection == Self.other)
        #expect(model.accountSwitchError?.contains("not logged in to github.com account octo-two") == true)
        model.clearAccountSwitchError()
        #expect(model.accountSwitchError == nil)
    }
}
