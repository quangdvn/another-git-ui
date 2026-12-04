import Foundation
import GHAuth

public enum SettingsKey {
    public static let ghPath = "ghPathOverride"
    public static let selectedAccount = "selectedAccount"
    public static let notifyReviewRequests = "notifyReviewRequests"
    /// Picking an account also runs `gh auth switch` (CR-04). Off by default.
    public static let switchGhAccount = "switchGhAccount"
    /// The linked local repositories, as JSON.
    public static let repositories = "repositories"
    /// The accounts the user picked for repositories: path → account storage key (CR-03).
    public static let repositoryAccounts = "repositoryAccounts"
    /// The pinned repositories' paths, in order (CR-06).
    public static let pinnedRepositories = "pinnedRepositories"
    /// The sidebar's folded repository groups (CR-05).
    public static let collapsedRepositoryGroups = "collapsedRepositoryGroups"
    /// The walkthrough version the user finished or skipped (CR-11).
    public static let walkthroughVersion = "walkthroughVersion"
    /// Check GitHub for a newer release once a day (M6 step 8). On unless turned off.
    public static let checkForUpdates = "checkForUpdates"
    /// The last check: when, its ETag, and the newest release then, as JSON.
    public static let updateCheck = "updateCheck"
    /// System, light or dark (CR-12).
    public static let appearance = "appearance"
    /// The command palette's recent item IDs, most recent first.
    public static let paletteRecents = "paletteRecents"
    /// The system-wide show/hide shortcut: a dictionary of `keyCode`, `modifiers` (Carbon bits) and `display`.
    public static let globalHotKey = "globalHotKey"
    /// Where the window was: `upNext`, `inbox:<section>` or `repository:<path>` (CR-16).
    public static let place = "place"
    /// The pull request selected in each inbox section, and in Up Next under `upNext`: → pull request ID (CR-16).
    public static let selectedPullRequests = "selectedPullRequests"
    /// The user's own autolink patterns, such as a tracker's issue keys, as JSON (M7).
    public static let autolinks = "autolinks"
    /// The editor that opens folders and files, by bundle ID (M8). Unset: the first one installed.
    public static let editor = "editor"

    /// Which panes a kind of list-and-detail screen shows: both, the list or the detail (CR-10).
    public static func paneFocus(_ screen: String) -> String {
        "paneFocus.\(screen)"
    }

    /// The list's width beside the detail on a kind of screen (CR-10).
    public static func paneListWidth(_ screen: String) -> String {
        "paneListWidth.\(screen)"
    }
}

/// Per-account files such as JSON snapshots. Never holds tokens.
/// `read` is synchronous so a snapshot can be shown in the window's first frame (files are a few KB).
public protocol FileStore: Sendable {
    func read(_ name: String, for account: AccountID) -> Data?
    func write(_ data: Data, _ name: String, for account: AccountID) async throws
}

/// `~/Library/Application Support/AnotherGitUI/<host>/<login>/<name>`, written atomically.
public struct DiskFileStore: FileStore {
    public let root: URL

    public init(root: URL = URL.applicationSupportDirectory.appending(path: "AnotherGitUI", directoryHint: .isDirectory)) {
        self.root = root
    }

    public func url(_ name: String, for account: AccountID) -> URL {
        root.appending(path: account.host, directoryHint: .isDirectory)
            .appending(path: account.login, directoryHint: .isDirectory)
            .appending(path: name)
    }

    public func read(_ name: String, for account: AccountID) -> Data? {
        try? Data(contentsOf: url(name, for: account))
    }

    public func write(_ data: Data, _ name: String, for account: AccountID) async throws {
        let url = url(name, for: account)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

extension AccountID {
    /// `host/login`, for UserDefaults.
    var storageKey: String { "\(host)/\(login)" }

    init?(storageKey: String) {
        let parts = storageKey.split(separator: "/", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        self.init(host: String(parts[0]), login: String(parts[1]))
    }
}
