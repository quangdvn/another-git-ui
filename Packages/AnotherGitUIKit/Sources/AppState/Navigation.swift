import Foundation
import GitEngine
import GitHubAPI
import Observation

/// A place in the main window's sidebar.
public enum SidebarItem: Hashable, Sendable {
    /// The inbox ranked by what's blocking someone (M9).
    case upNext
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
    public var sidebar: SidebarItem? = .upNext {
        didSet { save() }
    }
    /// The pull request selected in each inbox section.
    public var pullRequests: [InboxSection: PullRequestSummary.ID] = [:] {
        didSet { save() }
    }
    /// The pull request selected in Up Next.
    public var upNextPullRequest: PullRequestSummary.ID? {
        didSet { save() }
    }
    public var isPaletteShown = false
    /// Where every move is saved, once `restore` has run (CR-16).
    @ObservationIgnored private var defaults: UserDefaults?

    public init() {}

    /// Shows the section in the sidebar with the pull request selected in it.
    public func show(_ pullRequest: PullRequestSummary.ID, in section: InboxSection) {
        pullRequests[section] = pullRequest
        sidebar = .inbox(section)
    }

    /// Goes back to where the window was when the app last quit (CR-16), then saves every move in `defaults`: an inbox
    /// section, with the pull request selected in each section, or a repository that's still in `repositories`.
    public func restore(from defaults: UserDefaults, repositories: [Repository]) {
        let saved = defaults.dictionary(forKey: SettingsKey.selectedPullRequests) as? [String: PullRequestSummary.ID] ?? [:]
        pullRequests = Dictionary(uniqueKeysWithValues: saved.compactMap { section, id in InboxSection(rawValue: section).map { ($0, id) } })
        upNextPullRequest = saved[Self.upNextKey]
        let place = defaults.string(forKey: SettingsKey.place) ?? ""
        if place == Self.upNextKey {
            sidebar = .upNext
        } else if place.hasPrefix("inbox:"), let section = InboxSection(rawValue: String(place.dropFirst("inbox:".count))) {
            sidebar = .inbox(section)
        } else if place.hasPrefix("repository:") {
            let path = String(place.dropFirst("repository:".count))
            if let repository = repositories.first(where: { $0.path == path }) {
                sidebar = .repository(repository)
            }
        }
        self.defaults = defaults
    }

    /// Setup and a pull request opened from a link need gh before they can show anything, so they aren't saved: the
    /// app reopens on the place before them.
    private func save() {
        guard let defaults else { return }
        switch sidebar {
        case .upNext: defaults.set(Self.upNextKey, forKey: SettingsKey.place)
        case .inbox(let section): defaults.set("inbox:\(section.rawValue)", forKey: SettingsKey.place)
        case .repository(let repository): defaults.set("repository:\(repository.path)", forKey: SettingsKey.place)
        case .setup, .pullRequest, nil: break
        }
        var selected = Dictionary(uniqueKeysWithValues: pullRequests.map { ($0.key.rawValue, $0.value) })
        selected[Self.upNextKey] = upNextPullRequest
        defaults.set(selected, forKey: SettingsKey.selectedPullRequests)
    }

    /// Up Next's place, and the key of its selection among the sections' (an inbox section is never called that).
    static let upNextKey = "upNext"
}
