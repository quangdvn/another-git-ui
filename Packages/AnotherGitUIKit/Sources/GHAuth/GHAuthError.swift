import Foundation

public enum GHAuthError: Error, Sendable, Equatable, LocalizedError {
    case ghNotFound
    case ghTooOld
    case commandFailed(String)
    case unreadableOutput(String)

    public var errorDescription: String? {
        switch self {
        case .ghNotFound: "GitHub CLI (gh) wasn't found."
        case .ghTooOld: "This version of GitHub CLI is too old."
        case .commandFailed(let message): "gh failed: \(message)"
        case .unreadableOutput(let command): "The output of \(command) couldn't be read."
        }
    }

    public var recoverySuggestion: String? {
        switch self {
        case .ghNotFound: "Install it with Homebrew, or choose its location in Settings."
        case .ghTooOld: "Upgrade it, then check again."
        case .commandFailed, .unreadableOutput: "Run this in a terminal for details."
        }
    }

    /// The command that fixes or explains the problem, for the user to run in a terminal.
    public var fixCommand: String {
        switch self {
        case .ghNotFound: "brew install gh"
        case .ghTooOld: "brew upgrade gh"
        case .commandFailed, .unreadableOutput: "gh auth status"
        }
    }
}
