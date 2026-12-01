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

    @ObservationIgnored private let git: Git

    public init(scope: HistoryScope, repository: Repository, git: Git) {
        self.scope = scope
        self.repository = repository
        self.git = git
    }

    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let started = ContinuousClock.now
        do {
            switch scope {
            case .file(let path, let revision):
                fileRevisions = try await git.fileHistory(of: path, in: repository, from: revision)
                hasMore = fileRevisions.count == Git.pageSize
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

    /// The next page of a file's history.
    public func loadMore() async {
        guard hasMore, !isLoading, case .file(let path, let revision) = scope else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await git.fileHistory(of: path, in: repository, from: revision, skip: fileRevisions.count)
            fileRevisions += page
            hasMore = page.count == Git.pageSize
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
