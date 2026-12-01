import Foundation
import os
import Shell

let log = Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "GHAuth")

/// What the setup screen shows: where gh is, its version, and every signed-in account.
public struct SetupReport: Sendable, Equatable {
    public var gh: GhLocation?
    public var version: String?
    public var accounts: [GhAccount]
    public var problem: GHAuthError?

    public init(gh: GhLocation? = nil, version: String? = nil, accounts: [GhAccount] = [], problem: GHAuthError? = nil) {
        self.gh = gh
        self.version = version
        self.accounts = accounts
        self.problem = problem
    }

    /// gh works and at least one account can be used.
    public var isReady: Bool {
        problem == nil && accounts.contains { $0.status == .ok }
    }
}

public struct SetupCheck: Sendable {
    private let locator: GhLocator
    private let runner: any CommandRunner

    public init(locator: GhLocator, runner: any CommandRunner) {
        self.locator = locator
        self.runner = runner
    }

    public func run(ghPathOverride: String?) async -> SetupReport {
        guard let location = await locator.locate(override: ghPathOverride) else {
            log.notice("setup-check: gh=missing")
            return SetupReport(problem: .ghNotFound)
        }
        let gh = GhCLI(path: location.path, runner: runner)
        async let version = gh.version()
        var report = SetupReport(gh: location)
        do {
            report.accounts = try await gh.accounts()
        } catch let error as GHAuthError {
            report.problem = error
        } catch {
            report.problem = .commandFailed(error.localizedDescription)
        }
        report.version = try? await version
        log.notice("setup-check: gh=\(location.path, privacy: .public) accounts=\(report.accounts.count, privacy: .public)")
        return report
    }
}
