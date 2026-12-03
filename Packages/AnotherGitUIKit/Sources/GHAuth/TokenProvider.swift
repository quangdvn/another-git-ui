import Foundation

/// Hands out each account's token, read from gh and kept in memory only, for `lifetime` at most.
///
/// gh refreshes an expiring token once it's within 10 minutes of expiry (`refreshExpiryLeeway` in cli/cli's
/// `internal/config/refreshable.go`), so every token it hands out lives at least that long. Reading again after
/// 9 minutes means the app never holds an expired token, whether or not the account uses expiring credentials.
/// After an HTTP 401, call `invalidate` so the next request reads a fresh (possibly refreshed) token.
public actor TokenProvider {
    public static let defaultLifetime: Duration = .seconds(9 * 60)

    private struct Entry {
        var token: String
        var readAt: ContinuousClock.Instant
    }

    private var cli: GhCLI
    private let lifetime: Duration
    /// `ContinuousClock` keeps counting while the Mac sleeps, so a token read before a long sleep counts as old.
    private let now: @Sendable () -> ContinuousClock.Instant
    private var tokens: [AccountID: Entry] = [:]
    private var pending: [AccountID: Task<String, any Error>] = [:]

    public init(
        cli: GhCLI,
        lifetime: Duration = TokenProvider.defaultLifetime,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.cli = cli
        self.lifetime = lifetime
        self.now = now
    }

    /// Switches to another gh executable (e.g. a new path in Settings) and forgets every token.
    public func use(_ cli: GhCLI) {
        self.cli = cli
        tokens.removeAll()
    }

    public func token(for account: AccountID) async throws -> String {
        let entry = tokens[account]
        if let entry, now() - entry.readAt < lifetime {
            return entry.token
        }
        // Concurrent callers, including requests that all got a 401, share one `gh auth token`.
        if let task = pending[account] {
            return try await task.value
        }
        let cli = cli
        let task = Task { try await cli.token(host: account.host, login: account.login) }
        pending[account] = task
        defer { pending[account] = nil }
        let started = now()
        let token = try await task.value
        tokens[account] = Entry(token: token, readAt: now())
        let reason = entry.map { "aged \(Int(($0.readAt.duration(to: started)) / .seconds(1))) s" } ?? "none kept"
        log.notice("token: read \(account.login, privacy: .private)@\(account.host, privacy: .private) (\(reason, privacy: .public)) in \(Int((self.now() - started) / .milliseconds(1)), privacy: .public) ms")
        return token
    }

    /// Forgets the account's token after an HTTP 401. Given the token that was refused, a different (newer) token
    /// read since then stays: another request already replaced it.
    public func invalidate(_ account: AccountID, rejected: String? = nil) {
        if let rejected, let entry = tokens[account], entry.token != rejected {
            return
        }
        tokens[account] = nil
    }
}
