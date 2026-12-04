import Foundation
import GitEngine
import Observation

/// What a scoped history follows: one file across renames, or a range of its lines, from a revision back.
public enum HistoryScope: Hashable, Sendable {
    case file(path: String, revision: String)
    case lines(path: String, lines: ClosedRange<Int>, revision: String)

    public var path: String {
        switch self {
        case .file(let path, _), .lines(let path, _, _): path
        }
    }
}

/// The history of one file or of some of its lines.
@MainActor
@Observable
public final class ScopedHistoryStore {
    public let scope: HistoryScope
    public let repository: Repository
    /// For `.file`: each commit that changed the file, with the path it had then.
    public private(set) var fileRevisions: [FileRevision] = []
    /// For `.lines`: each commit that changed the lines, with the hunks for them.
    public private(set) var lineRevisions: [LineRevision] = []
    public private(set) var hasMore = false
    public private(set) var isLoading = false
    public private(set) var error: String?
    /// For `.file`, read when first shown (M8): its commits on a timeline, with their sizes, and whether there are more.
    public private(set) var timeline: [TimelineCommit]?
    public private(set) var timelineIsTruncated = false
    public private(set) var isLoadingTimeline = false
    /// Why the timeline couldn't be read; the list keeps its own `error` (review).
    public private(set) var timelineError: String?

    @ObservationIgnored private let git: Git
    @ObservationIgnored private let pageSize: Int
    /// How many of the file's commits the list has asked git for.
    @ObservationIgnored private var requested = 0

    public init(scope: HistoryScope, repository: Repository, git: Git, pageSize: Int = Git.pageSize) {
        self.scope = scope
        self.repository = repository
        self.git = git
        self.pageSize = pageSize
    }

    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let started = ContinuousClock.now
        do {
            switch scope {
            case .file(let path, let revision):
                requested = pageSize
                fileRevisions = try await git.fileHistory(of: path, in: repository, from: revision, limit: pageSize)
                hasMore = fileRevisions.count == pageSize
            case .lines(let path, let lines, let revision):
                lineRevisions = try await git.lineHistory(of: path, lines: lines, in: repository, from: revision)
            }
            error = nil
            let kind = switch scope {
            case .file: "file"
            case .lines: "lines"
            }
            log.notice("history: loaded \(kind, privacy: .public) commits=\(self.fileRevisions.count + self.lineRevisions.count, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// A file's whole history on a timeline, as far as `timelineLimit`: git/git's builtin/log.c, 1,046 commits, takes
    /// 1.0–1.6 s (2026-12-04).
    public func loadTimeline() async {
        guard timeline == nil, !isLoadingTimeline, case .file(let path, let revision) = scope else { return }
        timelineError = nil
        isLoadingTimeline = true
        defer { isLoadingTimeline = false }
        let started = ContinuousClock.now
        do {
            let read = try await git.timeline(repository, path: path, from: revision, limit: Self.timelineLimit)
            timeline = read.commits
            timelineIsTruncated = read.isTruncated
            log.notice("history: timeline of a file, \(read.commits.count, privacy: .public) commits in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch is CancellationError {
        } catch {
            timelineError = error.localizedDescription
        }
    }

    public static let timelineLimit = 20_000

    /// Reads the file's history as far as `id`, which the timeline chose and the list may not have reached yet: the
    /// timeline is the same walk, so its place there says how far, and one read gets there.
    public func reveal(_ id: String) async {
        guard hasMore, !fileRevisions.contains(where: { $0.id == id }), let index = timeline?.firstIndex(where: { $0.id == id }) else { return }
        await read(upTo: (index / pageSize + 1) * pageSize)
    }

    /// The next page of a file's history.
    public func loadMore() async {
        guard hasMore, !isLoading else { return }
        await read(upTo: requested + pageSize)
    }

    /// The file's first `limit` commits, read again from the start: `--skip` can't page a `--follow` walk, since it
    /// counts every commit git passes over and skips the renames among them (review). A shorter read that comes back
    /// after a longer one is dropped.
    private func read(upTo limit: Int) async {
        guard case .file(let path, let revision) = scope, limit > requested else { return }
        requested = limit
        isLoading = true
        defer { isLoading = false }
        do {
            let read = try await git.fileHistory(of: path, in: repository, from: revision, limit: limit)
            guard read.count >= fileRevisions.count else { return }
            fileRevisions = read
            hasMore = read.count == limit
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension RepositoryStore {
    public func historyStore(for scope: HistoryScope) -> ScopedHistoryStore {
        ScopedHistoryStore(scope: scope, repository: info?.repository ?? repository, git: git)
    }
}
