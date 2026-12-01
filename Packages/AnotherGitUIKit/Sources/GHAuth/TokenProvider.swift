import Foundation

/// Hands out each account's token, read from gh once and kept in memory only.
/// Call `invalidate` after an HTTP 401 so the next request reads a fresh (possibly refreshed) token.
public actor TokenProvider {
    private var cli: GhCLI
    private var tokens: [AccountID: String] = [:]
    private var pending: [AccountID: Task<String, any Error>] = [:]

    public init(cli: GhCLI) {
        self.cli = cli
    }

    /// Switches to another gh executable (e.g. a new path in Settings) and forgets every token.
    public func use(_ cli: GhCLI) {
        self.cli = cli
        tokens.removeAll()
    }

    public func token(for account: AccountID) async throws -> String {
        if let token = tokens[account] {
            return token
        }
        if let task = pending[account] {
            return try await task.value
        }
        let cli = cli
        let task = Task { try await cli.token(host: account.host, login: account.login) }
        pending[account] = task
        defer { pending[account] = nil }
        let token = try await task.value
        tokens[account] = token
        return token
    }

    public func invalidate(_ account: AccountID) {
        tokens[account] = nil
    }
}
