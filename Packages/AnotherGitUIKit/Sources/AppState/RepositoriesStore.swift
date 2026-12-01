import Foundation
import GitEngine
import Observation

/// The local repositories linked in the app. Only their paths are saved; nothing is written to the repositories.
@MainActor
@Observable
public final class RepositoriesStore {
    public private(set) var repositories: [Repository] = []
    /// Why the last add failed, in words that say what to do.
    public var addError: String?

    @ObservationIgnored private let git: Git
    @ObservationIgnored private let defaults: UserDefaults

    public init(git: Git, defaults: UserDefaults) {
        self.git = git
        self.defaults = defaults
        repositories = (defaults.data(forKey: SettingsKey.repositories)).flatMap { try? JSONDecoder().decode([Repository].self, from: $0) } ?? []
    }

    /// Links the repository at or above `url` (once) and returns it, so the caller can select it.
    @discardableResult
    public func add(_ url: URL) async -> Repository? {
        do {
            let repository = try await git.inspect(url).repository
            addError = nil
            if !repositories.contains(repository) {
                repositories.append(repository)
                save()
                log.notice("repositories: added \(repository.isBare ? "a bare repository" : "a worktree", privacy: .public), \(self.repositories.count, privacy: .public) linked")
            }
            return repository
        } catch {
            addError = error.localizedDescription
            return nil
        }
    }

    /// Unlinks the repository; its files stay as they are.
    public func remove(_ repository: Repository) {
        repositories.removeAll { $0 == repository }
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(repositories), forKey: SettingsKey.repositories)
    }
}

/// A commit and how to draw it in the graph.
public struct HistoryRow: Identifiable, Sendable, Equatable {
    public let commit: Commit
    public let graph: GraphRow

    public init(commit: Commit, graph: GraphRow) {
        self.commit = commit
        self.graph = graph
    }

    public var id: String { commit.id }
}

/// One repository's description and the pages of history loaded so far, laid out as a graph.
@MainActor
@Observable
public final class RepositoryStore {
    public let repository: Repository
    public private(set) var info: RepositoryInfo?
    public private(set) var rows: [HistoryRow] = []
    /// The graph columns the loaded rows need.
    public private(set) var graphColumns = 1
    public private(set) var hasMore = false
    public private(set) var isLoading = false
    public private(set) var error: String?

    @ObservationIgnored let git: Git
    @ObservationIgnored let lookUpPullRequests: PullRequestLookup?
    @ObservationIgnored private var layout = GraphLayout()

    public init(repository: Repository, git: Git, lookUpPullRequests: PullRequestLookup? = nil) {
        self.repository = repository
        self.git = git
        self.lookUpPullRequests = lookUpPullRequests
    }

    /// Describes the repository and loads the first page of history, both at once: only a detached HEAD needs another walk.
    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let started = ContinuousClock.now
        do {
            async let inspected = git.inspect(URL(fileURLWithPath: repository.path))
            async let firstPage = git.log(repository)
            let info = try await inspected
            var page = try await firstPage
            if Git.isDetached(info.head) {
                page = try await git.log(info)
            }
            let laidOut = await GraphLayout.add(page, to: GraphLayout())
            self.info = info
            layout = laidOut.layout
            rows = zip(page, laidOut.rows).map(HistoryRow.init)
            graphColumns = laidOut.rows.map(\.width).max() ?? 1
            hasMore = page.count == Git.pageSize
            error = nil
            let remote = info.gitHub.map { $0.host == "github.com" ? "github.com" : "other" } ?? "none"
            log.notice("repository: loaded format=\(info.objectFormat, privacy: .public) remote=\(remote, privacy: .public) commits=\(page.count, privacy: .public) columns=\(self.graphColumns, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The next page, when the list scrolls to its end.
    public func loadMore() async {
        guard hasMore, !isLoading, let info else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await git.log(info, skip: rows.count)
            let laidOut = await GraphLayout.add(page, to: layout)
            layout = laidOut.layout
            rows += zip(page, laidOut.rows).map(HistoryRow.init)
            graphColumns = max(graphColumns, laidOut.rows.map(\.width).max() ?? 1)
            hasMore = page.count == Git.pageSize
        } catch {
            self.error = error.localizedDescription
        }
    }
}
