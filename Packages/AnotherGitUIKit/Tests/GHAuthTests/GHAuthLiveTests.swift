import Foundation
import Shell
import Testing
@testable import GHAuth

/// Opt-in smoke test against the real gh: `AGUI_LIVE=1 swift test --package-path Packages/AnotherGitUIKit --filter GHAuthLiveTests`.
/// Prints logins only, never tokens.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE"] == "1"))
struct GHAuthLiveTests {
    @Test func listsTheRealAccounts() async throws {
        let runner = SubprocessRunner()
        let report = await SetupCheck(locator: GhLocator(runner: runner), runner: runner).run(ghPathOverride: nil)
        let gh = try #require(report.gh)
        print("live: gh=\(gh.path) source=\(gh.source) version=\(report.version ?? "?") accounts=\(report.accounts.map(\.id.description))")
        #expect(report.problem == nil)
        #expect(!report.accounts.isEmpty)
    }
}
