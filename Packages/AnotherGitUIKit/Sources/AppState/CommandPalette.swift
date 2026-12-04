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
        /// A place in the shown repository (M8).
        case git(Repository, RepositoryPaletteTarget)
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

    /// A branch, tag, commit, file or view of a repository (M8). Its ID names the repository, so a recent one doesn't
    /// stand for another repository's branch of the same name.
    public static func git(_ target: RepositoryPaletteTarget, in repository: Repository, title: String, subtitle: String) -> PaletteItem {
        PaletteItem(id: "git:\(repository.path):\(target.id)", title: title, subtitle: subtitle, action: .git(repository, target))
    }

    public static func branch(_ ref: Ref, in repository: Repository) -> PaletteItem {
        .git(.branch(ref), in: repository, title: ref.name, subtitle: "\(ref.kind == .remoteBranch ? "Remote branch" : "Branch") · \(repository.name)")
    }

    public static func tag(_ tag: Tag, in repository: Repository) -> PaletteItem {
        .git(.tag(name: tag.name, commit: tag.commit), in: repository, title: tag.name, subtitle: "Tag · \(repository.name)")
    }

    /// Its subject, then the short ID, so either finds it.
    public static func commit(_ commit: Commit, in repository: Repository) -> PaletteItem {
        .git(.commit(id: commit.id), in: repository, title: commit.subject, subtitle: "\(commit.shortID) · \(commit.authorName) · \(repository.name)")
    }

    /// The file's name, then its path, so "log" finds builtin/log.c and "builtin log" too.
    public static func file(_ path: String, in repository: Repository) -> PaletteItem {
        .git(.file(path: path), in: repository, title: (path as NSString).lastPathComponent, subtitle: path)
    }

    public static func view(_ target: RepositoryPaletteTarget, in repository: Repository) -> PaletteItem {
        switch target {
        case .searchHistory:
            .git(target, in: repository, title: "Search History…", subtitle: "Messages, authors, files and changes in \(repository.name)")
        default:
            .git(target, in: repository, title: "Jump to HEAD", subtitle: "The checked-out commit in \(repository.name)")
        }
    }
}

/// Where ⌘K goes in the shown repository (M8), all read-only: a branch, tag or commit in the graph, a file's history,
/// or one of the history's views.
public enum RepositoryPaletteTarget: Sendable, Hashable {
    case branch(Ref)
    case tag(name: String, commit: String)
    case commit(id: String)
    case file(path: String)
    case jumpToHead
    case searchHistory
    /// From an editor's link (M8): a file's blame, at a line when the link names one, and a line's history.
    case blame(path: String, line: Int?)
    case lineHistory(path: String, line: Int)

    var id: String {
        switch self {
        case .branch(let ref): "branch:\(ref.fullName)"
        case .tag(let name, _): "tag:\(name)"
        case .commit(let id): "commit:\(id)"
        case .file(let path): "file:\(path)"
        case .jumpToHead: "jump-to-head"
        case .searchHistory: "search-history"
        case .blame(let path, let line): "blame:\(path):\(line ?? 0)"
        case .lineHistory(let path, let line): "line-history:\(path):\(line)"
        }
    }

    /// The shortcut that does the same in the repository.
    public var shortcut: String? {
        switch self {
        case .jumpToHead: "⌘J"
        case .searchHistory: "⌘F"
        default: nil
        }
    }
}

public enum PaletteCommand: Sendable, Hashable {
    case showUpNext
    case showSection(InboxSection)
    case addRepository
    case refresh
    case setup
    case settings
    case switchAccount(AccountID)

    /// Up Next and the inbox sections, the window's commands, then a switch to each account that isn't shown.
    public static func all(accounts: [AccountID], selected: AccountID?) -> [PaletteCommand] {
        [.showUpNext] + InboxSection.allCases.map(PaletteCommand.showSection) + [.addRepository, .refresh, .setup, .settings]
            + accounts.filter { $0 != selected }.map(PaletteCommand.switchAccount)
    }

    var id: String {
        switch self {
        case .showUpNext: "up-next"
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
        case .showUpNext: "Up Next"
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
        case .showUpNext, .showSection: "Inbox"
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
                lookUpQuery()
            }
        }
    }
    public private(set) var results: [PaletteResult] = []
    public var selection: PaletteItem.ID?
    public private(set) var recents: [String]

    /// The repository the palette also searches (M8), while one is shown.
    public private(set) var repositoryName: String?

    @ObservationIgnored private var candidates: [Candidate] = []
    @ObservationIgnored private var candidateIDs: Set<String> = []
    @ObservationIgnored private let defaults: UserDefaults
    /// The ranking under way off the main actor, for a palette holding more than `syncLimit` items (M8).
    @ObservationIgnored private(set) var ranking: Task<Void, Never>?
    @ObservationIgnored private var rankings = 0
    /// Whether the ranking under way keeps the selection, as one for added items does.
    @ObservationIgnored private var rankingKeepsSelection = false
    /// Counts the palette's openings, so items read for one don't join the next, maybe in another repository.
    @ObservationIgnored private var opens = 0
    /// Finds what a query names that the palette doesn't hold yet: a commit by its ID, beyond the loaded history (M8).
    @ObservationIgnored private var lookUp: (@MainActor (String) async -> PaletteItem?)?
    @ObservationIgnored private var lookUps = 0

    static let recentLimit = 8
    /// Up to this many items are ranked at once, on every key (about 1 ms). A repository's files, tags and commits can
    /// be tens of thousands: git/git's 26,096 took 14 ms a key, so those are ranked off the main actor.
    static let syncLimit = 2_000
    /// A subtitle match (repository, number, author, path) ranks below the same match in a title.
    nonisolated static let subtitlePenalty = 8

    struct Candidate: Sendable {
        let item: PaletteItem
        let title: FuzzyText
        let subtitle: FuzzyText

        init(_ item: PaletteItem) {
            self.item = item
            title = FuzzyText(item.title)
            subtitle = FuzzyText(item.subtitle)
        }
    }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        recents = defaults.stringArray(forKey: SettingsKey.paletteRecents) ?? []
    }

    /// Indexes what the palette can find, clears the query, and shows the recent items first. In a repository,
    /// `lookUp` finds a commit by an ID the loaded history doesn't hold.
    public func open(_ items: [PaletteItem], repositoryName: String? = nil, lookUp: (@MainActor (String) async -> PaletteItem?)? = nil) {
        opens += 1
        candidates = items.map(Candidate.init)
        candidateIDs = Set(items.map(\.id))
        self.repositoryName = repositoryName
        self.lookUp = lookUp
        lookUps += 1
        query = ""
        rank()
        log.notice("palette: opened items=\(items.count, privacy: .public) recent=\(self.results.prefix { $0.isRecent }.count, privacy: .public)")
    }

    /// Adds what was read after the palette opened, such as a repository's commits, tags and files, keeping the
    /// selection when it's still listed. They're indexed off the main actor: a big repository has tens of thousands.
    public func add(_ items: [PaletteItem]) async {
        let opened = opens
        let new = items.filter { !candidateIDs.contains($0.id) }
        guard !new.isEmpty else { return }
        let indexed = await Self.index(new)
        // Read for a palette that has closed and opened again since, maybe in another repository.
        guard opens == opened, !Task.isCancelled else { return }
        // Another read may have added some of them meanwhile.
        let fresh = indexed.filter { !candidateIDs.contains($0.item.id) }
        candidates += fresh
        candidateIDs.formUnion(fresh.map(\.item.id))
        rank(keepingSelection: true)
    }

    nonisolated static func index(_ items: [PaletteItem]) async -> [Candidate] {
        items.map(Candidate.init)
    }

    /// The results of the query as typed, once a ranking off the main actor ends.
    func settle() async {
        await ranking?.value
    }

    /// A query of 4 to 64 hex digits can be a commit the loaded history doesn't hold yet: it's looked up, and added.
    private func lookUpQuery() {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard let lookUp, (4...64).contains(text.count), text.allSatisfy(\.isHexDigit) else { return }
        lookUps += 1
        let serial = lookUps
        Task { [weak self] in
            guard let item = await lookUp(text), let self, self.lookUps == serial else { return }
            await self.add([item])
        }
    }

    /// ↑ and ↓: moves the selection, stopping at the first and last result.
    public func moveSelection(by offset: Int) {
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == selection } ?? (offset > 0 ? -1 : results.count)
        selection = results[min(max(index + offset, 0), results.count - 1)].id
    }

    /// The selected (or given) result's item, remembered as the most recent one.
    public func choose(_ id: PaletteItem.ID? = nil) -> PaletteItem? {
        // Return right after a key: the results must be the query's, not the ones before it.
        if id == nil, ranking != nil {
            ranking?.cancel()
            ranking = nil
            apply(Self.rank(candidates, query: query, recents: recents), keepingSelection: rankingKeepsSelection)
        }
        guard let result = results.first(where: { $0.id == (id ?? selection) }) else { return nil }
        recents.removeAll { $0 == result.id }
        recents.insert(result.id, at: 0)
        recents = Array(recents.prefix(Self.recentLimit))
        defaults.set(recents, forKey: SettingsKey.paletteRecents)
        let kind = switch result.item.action {
        case .pullRequest: "pull-request"
        case .repository: "repository"
        case .command: "command"
        case .git(_, let target): String(target.id.prefix { $0 != ":" })
        }
        log.notice("palette: chose \(kind, privacy: .public) rank=\((self.results.firstIndex(of: result) ?? 0) + 1, privacy: .public) of \(self.results.count, privacy: .public) queryLength=\(self.query.count, privacy: .public)")
        return result.item
    }

    private func rank(keepingSelection: Bool = false) {
        // Taking over from a ranking for a new query: the selection belongs to the query before, so it can't be kept.
        let keepingSelection = keepingSelection && (ranking == nil || rankingKeepsSelection)
        rankings += 1
        ranking?.cancel()
        ranking = nil
        guard candidates.count > Self.syncLimit else {
            apply(Self.rank(candidates, query: query, recents: recents), keepingSelection: keepingSelection)
            return
        }
        rankingKeepsSelection = keepingSelection
        let serial = rankings
        let (candidates, query, recents) = (candidates, query, recents)
        ranking = Task { [weak self] in
            let results = await Self.rankApart(candidates, query: query, recents: recents)
            guard let self, !Task.isCancelled, self.rankings == serial else { return }
            self.ranking = nil
            self.apply(results, keepingSelection: keepingSelection)
        }
    }

    private func apply(_ ranked: [PaletteResult], keepingSelection: Bool) {
        let selected = selection
        results = ranked
        if keepingSelection, let selected, ranked.contains(where: { $0.id == selected }) {
            selection = selected
        } else {
            selection = ranked.first?.id
        }
    }

    /// A word that starts a commit's ID scores as a run of its length at the start of a title: above any fuzzy match of it.
    nonisolated static func idScore(_ length: Int) -> Int {
        (FuzzyText.Score.match + FuzzyText.Score.start) * length + FuzzyText.Score.start * FuzzyText.Score.firstCharacterMultiplier
    }

    /// `rank` off the main actor.
    nonisolated static func rankApart(_ candidates: [Candidate], query: String, recents: [String]) async -> [PaletteResult] {
        rank(candidates, query: query, recents: recents)
    }

    /// At most this many results: the list shows seven and a half rows, and a long list costs a redraw on every key.
    nonisolated static let resultLimit = 200

    /// Best score first. Ties go to the more recent item, then the shorter title, then the order given. Each word of
    /// the query has to match the title or the subtitle. Every item is scored, and only those shown get their matched
    /// positions worked out.
    nonisolated static func rank(_ candidates: [Candidate], query: String, recents: [String], limit: Int = resultLimit) -> [PaletteResult] {
        var recency: [String: Int] = [:]
        for (index, id) in recents.enumerated() where recency[id] == nil {
            recency[id] = index
        }
        let typed = query.split(whereSeparator: \.isWhitespace).prefix(64).map { $0.lowercased() }
        let words = typed.map { FuzzyText.fold($0) }
        // A commit's subtitle holds its short ID only: a longer hex word, such as a pasted SHA, has to start its ID.
        let idWords = typed.map { $0.count >= 4 && $0.allSatisfy(\.isHexDigit) }
        guard !words.isEmpty else {
            let recent = candidates.filter { recency[$0.item.id] != nil }.sorted { recency[$0.item.id]! < recency[$1.item.id]! }
            let rest = candidates.lazy.filter { recency[$0.item.id] == nil }.prefix(max(0, limit - recent.count))
            return recent.prefix(limit).map { PaletteResult(item: $0.item, titleMatches: [], subtitleMatches: [], isRecent: true) }
                + rest.map { PaletteResult(item: $0.item, titleMatches: [], subtitleMatches: [], isRecent: false) }
        }

        struct Scored {
            let index: Int
            let score: Int
            let recency: Int
            /// Bit n: the query's word n matched the title, not the subtitle.
            let inTitle: UInt64
            /// Bit n: the query's word n starts the commit's ID.
            let inID: UInt64
        }
        var scored: [Scored] = []
        for (index, candidate) in candidates.enumerated() {
            if index % 1_024 == 1_023, Task.isCancelled {
                return []
            }
            var score = 0
            var inTitle: UInt64 = 0
            var inID: UInt64 = 0
            var matchesAll = true
            for (offset, word) in words.enumerated() {
                if idWords[offset], case .git(_, .commit(let id)) = candidate.item.action, id.hasPrefix(typed[offset]) {
                    score += idScore(typed[offset].count)
                    inID |= 1 << offset
                    continue
                }
                let title = candidate.title.score(word)
                let subtitle = candidate.subtitle.score(word).map { $0 - subtitlePenalty }
                if let title, title >= subtitle ?? .min {
                    score += title
                    inTitle |= 1 << offset
                } else if let subtitle {
                    score += subtitle
                } else {
                    matchesAll = false
                    break
                }
            }
            if matchesAll {
                scored.append(Scored(index: index, score: score, recency: recency[candidate.item.id] ?? .max, inTitle: inTitle, inID: inID))
            }
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.recency != b.recency { return a.recency < b.recency }
            let lengthA = candidates[a.index].title.folded.count, lengthB = candidates[b.index].title.folded.count
            if lengthA != lengthB { return lengthA < lengthB }
            return a.index < b.index
        }
        return scored.prefix(limit).map { entry in
            let candidate = candidates[entry.index]
            var titleMatches = Set<Int>()
            var subtitleMatches = Set<Int>()
            for (offset, word) in words.enumerated() {
                if entry.inID & (1 << offset) != 0 {
                    // The short ID that starts the subtitle.
                    subtitleMatches.formUnion(0..<min(word.count, 7))
                } else if entry.inTitle & (1 << offset) != 0 {
                    titleMatches.formUnion(candidate.title.match(word)?.positions ?? [])
                } else {
                    subtitleMatches.formUnion(candidate.subtitle.match(word)?.positions ?? [])
                }
            }
            return PaletteResult(item: candidate.item, titleMatches: titleMatches.sorted(), subtitleMatches: subtitleMatches.sorted(),
                                 isRecent: entry.recency != .max)
        }
    }
}
