import Foundation
import GHAuth
import GitEngine
import GitHubAPI
import Observation

/// Something the command palette can go to or run.
public struct PaletteItem: Identifiable, Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case pullRequest(PullRequestSummary, InboxSection)
        case repository(Repository)
        case command(PaletteCommand)
    }

    /// Stable across launches, so recent items can be saved.
    public let id: String
    public let title: String
    public let subtitle: String
    public let action: Action

    public init(id: String, title: String, subtitle: String, action: Action) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.action = action
    }

    public static func pullRequest(_ pullRequest: PullRequestSummary, in section: InboxSection) -> PaletteItem {
        PaletteItem(
            id: "pr:\(pullRequest.id)", title: pullRequest.title,
            subtitle: "\(pullRequest.repository) #\(pullRequest.number) · \(pullRequest.author ?? "ghost")",
            action: .pullRequest(pullRequest, section)
        )
    }

    public static func repository(_ repository: Repository) -> PaletteItem {
        PaletteItem(
            id: "repo:\(repository.path)", title: repository.name,
            subtitle: (repository.path as NSString).abbreviatingWithTildeInPath, action: .repository(repository)
        )
    }

    public static func command(_ command: PaletteCommand) -> PaletteItem {
        PaletteItem(id: "command:\(command.id)", title: command.title, subtitle: command.subtitle, action: .command(command))
    }
}

public enum PaletteCommand: Sendable, Hashable {
    case showSection(InboxSection)
    case addRepository
    case refresh
    case setup
    case settings
    case switchAccount(AccountID)

    /// The inbox sections, the window's commands, then a switch to each account that isn't shown.
    public static func all(accounts: [AccountID], selected: AccountID?) -> [PaletteCommand] {
        InboxSection.allCases.map(PaletteCommand.showSection) + [.addRepository, .refresh, .setup, .settings]
            + accounts.filter { $0 != selected }.map(PaletteCommand.switchAccount)
    }

    var id: String {
        switch self {
        case .showSection(let section): "section-\(section.rawValue)"
        case .addRepository: "add-repository"
        case .refresh: "refresh"
        case .setup: "setup"
        case .settings: "settings"
        case .switchAccount(let account): "account-\(account.storageKey)"
        }
    }

    public var title: String {
        switch self {
        case .showSection(let section): section.title
        case .addRepository: "Add Repository…"
        case .refresh: "Refresh"
        case .setup: "Setup"
        case .settings: "Settings…"
        case .switchAccount(let account): "Switch to \(account.login)"
        }
    }

    public var subtitle: String {
        switch self {
        case .showSection: "Inbox"
        case .addRepository: "Link a local clone"
        case .refresh: "Reload what's shown"
        case .setup: "Check gh and its accounts"
        case .settings: "gh path and notifications"
        case .switchAccount(let account): "\(account.host) · gh's active account doesn't change"
        }
    }

    /// The menu or toolbar shortcut that runs the same thing.
    public var shortcut: String? {
        switch self {
        case .addRepository: "⌘O"
        case .refresh: "⌘R"
        case .settings: "⌘,"
        default: nil
        }
    }
}

/// An item that matches the query, with the character offsets to highlight.
public struct PaletteResult: Identifiable, Sendable, Equatable {
    public let item: PaletteItem
    public let titleMatches: [Int]
    public let subtitleMatches: [Int]
    public let isRecent: Bool

    public var id: String { item.id }
}

/// The ⌘K palette: ranks the inbox's pull requests, the linked repositories and the commands as the query is typed.
/// With no query it lists the recent items first. Recent items are saved as IDs only.
@MainActor
@Observable
public final class CommandPaletteStore {
    public var query = "" {
        didSet {
            if query != oldValue {
                rank()
            }
        }
    }
    public private(set) var results: [PaletteResult] = []
    public var selection: PaletteItem.ID?
    public private(set) var recents: [String]

    @ObservationIgnored private var candidates: [Candidate] = []
    @ObservationIgnored private let defaults: UserDefaults

    static let recentLimit = 8
    /// A subtitle match (repository, number, author, path) ranks below the same match in a title.
    static let subtitlePenalty = 8

    struct Candidate: Sendable {
        let item: PaletteItem
        let title: FuzzyText
        let subtitle: FuzzyText
    }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        recents = defaults.stringArray(forKey: SettingsKey.paletteRecents) ?? []
    }

    /// Indexes what the palette can find, clears the query, and shows the recent items first.
    public func open(_ items: [PaletteItem]) {
        candidates = items.map { Candidate(item: $0, title: FuzzyText($0.title), subtitle: FuzzyText($0.subtitle)) }
        query = ""
        rank()
        log.notice("palette: opened items=\(items.count, privacy: .public) recent=\(self.results.prefix { $0.isRecent }.count, privacy: .public)")
    }

    /// ↑ and ↓: moves the selection, stopping at the first and last result.
    public func moveSelection(by offset: Int) {
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == selection } ?? (offset > 0 ? -1 : results.count)
        selection = results[min(max(index + offset, 0), results.count - 1)].id
    }

    /// The selected (or given) result's item, remembered as the most recent one.
    public func choose(_ id: PaletteItem.ID? = nil) -> PaletteItem? {
        guard let result = results.first(where: { $0.id == (id ?? selection) }) else { return nil }
        recents.removeAll { $0 == result.id }
        recents.insert(result.id, at: 0)
        recents = Array(recents.prefix(Self.recentLimit))
        defaults.set(recents, forKey: SettingsKey.paletteRecents)
        let kind = switch result.item.action {
        case .pullRequest: "pull-request"
        case .repository: "repository"
        case .command: "command"
        }
        log.notice("palette: chose \(kind, privacy: .public) rank=\((self.results.firstIndex(of: result) ?? 0) + 1, privacy: .public) of \(self.results.count, privacy: .public) queryLength=\(self.query.count, privacy: .public)")
        return result.item
    }

    private func rank() {
        results = Self.rank(candidates, query: query, recents: recents)
        selection = results.first?.id
    }

    /// Best score first. Ties go to the more recent item, then the shorter title, then the order given.
    /// Each word of the query has to match the title or the subtitle.
    static func rank(_ candidates: [Candidate], query: String, recents: [String]) -> [PaletteResult] {
        var recency: [String: Int] = [:]
        for (index, id) in recents.enumerated() where recency[id] == nil {
            recency[id] = index
        }
        let words = query.split(whereSeparator: \.isWhitespace).map { $0.map(FuzzyText.fold) }
        guard !words.isEmpty else {
            let recent = candidates.filter { recency[$0.item.id] != nil }.sorted { recency[$0.item.id]! < recency[$1.item.id]! }
            let rest = candidates.filter { recency[$0.item.id] == nil }
            return recent.map { PaletteResult(item: $0.item, titleMatches: [], subtitleMatches: [], isRecent: true) }
                + rest.map { PaletteResult(item: $0.item, titleMatches: [], subtitleMatches: [], isRecent: false) }
        }

        var scored: [(result: PaletteResult, score: Int, order: Int)] = []
        for (order, candidate) in candidates.enumerated() {
            var score = 0
            var titleMatches = Set<Int>()
            var subtitleMatches = Set<Int>()
            var matchesAll = true
            for word in words {
                let inTitle = candidate.title.match(word)
                let inSubtitle = candidate.subtitle.match(word)
                let subtitleScore = inSubtitle.map { $0.score - subtitlePenalty }
                if let inTitle, inTitle.score >= subtitleScore ?? .min {
                    score += inTitle.score
                    titleMatches.formUnion(inTitle.positions)
                } else if let inSubtitle, let subtitleScore {
                    score += subtitleScore
                    subtitleMatches.formUnion(inSubtitle.positions)
                } else {
                    matchesAll = false
                    break
                }
            }
            guard matchesAll else { continue }
            let result = PaletteResult(
                item: candidate.item, titleMatches: titleMatches.sorted(), subtitleMatches: subtitleMatches.sorted(),
                isRecent: recency[candidate.item.id] != nil
            )
            scored.append((result, score, order))
        }
        return scored.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            let recentA = recency[a.result.id] ?? .max, recentB = recency[b.result.id] ?? .max
            if recentA != recentB { return recentA < recentB }
            if a.result.item.title.count != b.result.item.title.count { return a.result.item.title.count < b.result.item.title.count }
            return a.order < b.order
        }
        .map(\.result)
    }
}
