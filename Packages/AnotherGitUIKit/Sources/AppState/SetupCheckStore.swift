import GHAuth
import Observation

/// Drives the setup-check screen: runs the check and publishes the latest report.
@MainActor
@Observable
public final class SetupCheckStore {
    public private(set) var report: SetupReport?
    public private(set) var isChecking = false

    private let check: @Sendable (String?) async -> SetupReport
    private var generation = 0

    public init(check: @escaping @Sendable (String?) async -> SetupReport) {
        self.check = check
    }

    public convenience init(setupCheck: SetupCheck) {
        self.init { await setupCheck.run(ghPathOverride: $0) }
    }

    /// gh's active account on `account`'s host is now `account`, because the app switched it: the report says so
    /// without running gh again (BF-06).
    public func markActive(_ account: AccountID) {
        report?.accounts.markActive(account)
    }

    /// Runs a new check. Only the most recent call updates the state, so a slow, superseded check can't win.
    /// A cancelled check (e.g. its view went away) leaves the previous report in place.
    public func refresh(ghPathOverride: String?) async {
        generation += 1
        let current = generation
        isChecking = true
        let result = await check(ghPathOverride)
        guard current == generation else {
            return
        }
        isChecking = false
        if !Task.isCancelled {
            report = result
        }
    }
}
