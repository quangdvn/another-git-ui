import Foundation
import GHAuth
import GitHubAPI
import Shell
import Testing
@testable import AppState

/// CR-11: the walkthrough opens once per version, after Setup has passed, and again from the menus.
@MainActor
@Suite struct WalkthroughTests {
    /// A model after a real setup check, against a gh that's signed in, or missing.
    func checkedModel(_ defaults: UserDefaults, ghInstalled: Bool = true) async -> AppModel {
        let runner = FakeCommandRunner { command in
            switch command.arguments {
            case ["--version"]:
                .exited(0, stdout: "gh version 2.106.0 (2026-11-25)\n")
            case ["auth", "status", "--json", "hosts"]:
                .exited(0, stdout: #"{"hosts":{"github.com":[{"state":"success","active":true,"host":"github.com","login":"octo","tokenSource":"keyring","scopes":"repo, read:org","gitProtocol":"ssh"}]}}"#)
            default:
                .exited(1)
            }
        }
        let locator = GhLocator(runner: runner, loginShell: "/bin/zsh", isExecutable: { ghInstalled && $0 == "/opt/homebrew/bin/gh" })
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: locator, runner: runner), files: MemoryFiles(),
                             notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults) { FakeHTTPTransport { HTTPURLResponse.reply(500, "{}", to: $0) } }
        await model.check()
        return model
    }

    func defaults(_ test: String) throws -> UserDefaults {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.Walkthrough.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func opensOnceUntilANewVersion() async throws {
        let defaults = try defaults(#function)
        let first = await checkedModel(defaults)
        #expect(first.isWalkthroughShown)
        first.finishWalkthrough()
        #expect(!first.isWalkthroughShown)

        #expect(await !checkedModel(defaults).isWalkthroughShown)
        defaults.set(AppModel.walkthroughVersion - 1, forKey: SettingsKey.walkthroughVersion)
        #expect(await checkedModel(defaults).isWalkthroughShown)
    }

    @Test func waitsForSetupAndReplaysFromTheMenu() async throws {
        let defaults = try defaults(#function)
        let model = await checkedModel(defaults, ghInstalled: false)
        #expect(!model.isWalkthroughShown)

        defaults.set(AppModel.walkthroughVersion, forKey: SettingsKey.walkthroughVersion)
        model.showWalkthrough()
        #expect(model.isWalkthroughShown)
    }
}
