import GitEngine
import GitHubAPI
import Observation

/// A place in the main window's sidebar.
public enum SidebarItem: Hashable, Sendable {
    case inbox(InboxSection)
    case repository(Repository)
    case setup
    /// A pull request opened by link that isn't in the inbox; it has no row of its own.
    case pullRequest(PullRequestSummary)
}

/// Where the main window is. It's part of the model, so the command palette can move it as well as the sidebar.
@MainActor
@Observable
public final class Navigation {
    public var sidebar: SidebarItem? = .inbox(.reviewRequested)
    /// The pull request selected in each inbox section.
    public var pullRequests: [InboxSection: PullRequestSummary.ID] = [:]
    public var isPaletteShown = false

    public init() {}

    /// Shows the section in the sidebar with the pull request selected in it.
    public func show(_ pullRequest: PullRequestSummary.ID, in section: InboxSection) {
        pullRequests[section] = pullRequest
        sidebar = .inbox(section)
    }
}
