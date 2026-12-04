import Foundation
import GitEngine
import GitHubAPI
import Observation
import Summaries

/// "Explain": a summary of a pull request or a commit, written on request by a language model (Apple Intelligence
/// on this Mac in the app).
@MainActor
@Observable
public final class SummaryStore {
    public enum State: Equatable, Sendable {
        case idle
        case working(SummaryProgress)
        /// The summary, and who wrote it.
        case done(String, by: String)
        case failed(String)
    }

    public private(set) var state: State = .idle
    /// Each file's sentence by path, as the files are read (M9 step 6), for a file list to show beside the file.
    public private(set) var fileSentences: [String: String] = [:]

    @ObservationIgnored private let makeModel: @Sendable () throws -> any TextModel
    @ObservationIgnored private let change: @MainActor () async throws -> Change
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Counts the runs, so one that was reset can't show its summary over a newer run's.
    @ObservationIgnored private var runs = 0
    /// What the model answered, kept while the app runs: after a push, only the files that changed are read again.
    @ObservationIgnored private let cache = SummaryCache()

    public init(makeModel: @escaping @Sendable () throws -> any TextModel, change: @escaping @MainActor () async throws -> Change) {
        self.makeModel = makeModel
        self.change = change
    }

    public var isWorking: Bool {
        if case .working = state { true } else { false }
    }

    /// Starts `explain()` in the background, so it goes on when the view that asked goes away.
    public func start() {
        guard !isWorking else { return }
        task = Task { await explain() }
    }

    /// As `start()`, but forgets what the model answered before, so every file is read again.
    public func startFresh() {
        guard !isWorking else { return }
        cache.removeAll()
        start()
    }

    /// Stops a summary nobody will see, such as a commit's after another commit is selected.
    public func cancel() {
        task?.cancel()
        task = nil
    }

    /// Stops any summary and drops the one shown, as when Compare's refs change (M8).
    public func reset() {
        cancel()
        runs += 1
        state = .idle
        fileSentences = [:]
    }

    public func explain() async {
        guard !isWorking else { return }
        runs += 1
        let run = runs
        state = .working(SummaryProgress(done: 0, total: 1))
        fileSentences = [:]
        let started = ContinuousClock.now
        do {
            let model = try makeModel()
            let change = try await change()
            let summary = try await Summarizer(model: model, cache: cache).explain(change) { @MainActor [weak self] progress in
                guard let self, self.runs == run else { return }
                self.state = .working(progress)
            } sentence: { @MainActor [weak self] path, sentence in
                guard let self, self.runs == run else { return }
                self.fileSentences[path] = sentence
            }
            // Reset meanwhile: this summary is for something no longer shown.
            guard runs == run else { return }
            state = .done(summary, by: model.name)
            log.notice("summary: \(change.kind.rawValue, privacy: .public) files=\(change.files.count, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch is CancellationError {
            if runs == run {
                state = .idle
                fileSentences = [:]
            }
        } catch {
            guard runs == run else { return }
            state = .failed(error.localizedDescription)
            fileSentences = [:]
            log.error("summary: failed: \(String(describing: error), privacy: .private)")
        }
    }
}

extension PullRequestStore {
    /// The pull request as the summarizer reads it: the description, and each changed file's diff.
    func changeToExplain() async throws -> Change {
        if detail == nil {
            await load()
        }
        if files == nil {
            await loadFiles()
        }
        guard let files else {
            throw SummaryError.unavailable(filesError ?? "The pull request's files didn't load.")
        }
        // In review order, so the files that matter most are read first and, past 40, the rest are only named.
        // Off the main actor: the head's .gitattributes is the author's, and matching it can take a second or two.
        guard let entries = await ReviewOrder.ordered(files, attributes: gitAttributes, openPullRequests: openPullRequests, excluding: summary.number) else {
            throw CancellationError()
        }
        return Change(kind: .pullRequest, title: summary.title, description: detail?.bodyText ?? "",
                      files: entries.map { Change.File(path: $0.file.path, hunks: $0.file.hunks, note: Self.note(for: $0)) })
    }

    /// What the model needn't read: generated, vendored and lock files, deleted files and pure renames.
    static func note(for entry: ReviewOrder.Entry) -> String? {
        let file = entry.file
        if file.status == "removed" {
            return "Deleted file."
        }
        if file.status == "renamed", file.additions + file.deletions == 0 {
            return "Renamed from \(file.previousPath ?? "another path"), with no other change."
        }
        switch entry.kind {
        case .generated: return "Generated file."
        case .vendored: return "Vendored code."
        case .lockfile: return "Dependency lockfile."
        case .code, .test: return nil
        }
    }
}

extension CommitStore {
    /// The commit as the summarizer reads it: the message, and each changed file's diff.
    func changeToExplain() async throws -> Change {
        if detail == nil {
            await load()
        }
        guard let detail else {
            throw SummaryError.unavailable(error ?? "The commit's changes didn't load.")
        }
        return Change(kind: .commit, title: commit.subject, description: detail.body,
                      files: detail.files.map { Change.File(path: $0.path, hunks: $0.hunks) })
    }
}

extension WorkingChangesStore {
    /// The uncommitted changes as the summarizer reads them: what's staged, what isn't and the untracked files, each
    /// file's path saying which, so a file with both staged and unstaged changes isn't read as one diff.
    func changeToExplain() async throws -> Change {
        if changes == nil {
            await load(status)
        }
        guard let changes else {
            throw SummaryError.unavailable(error ?? "The uncommitted changes didn't load.")
        }
        let files = changes.staged.map { Change.File(path: "\($0.path) (staged)", hunks: $0.hunks) }
            + changes.unstaged.map { Change.File(path: "\($0.path) (not staged)", hunks: $0.hunks) }
            + changes.untracked.map { Change.File(path: "\($0.path) (new, untracked)", hunks: $0.hunks) }
        return Change(kind: .workingChanges, title: title, description: "", files: files)
    }
}

extension StashStore {
    /// The stash as the summarizer reads it (M8): its message, then each file's diff, an untracked file's path saying so.
    func changeToExplain() async throws -> Change {
        if changes == nil {
            await load()
        }
        guard let changes else {
            throw SummaryError.unavailable(error ?? "The stash's changes didn't load.")
        }
        let files = changes.files.map { Change.File(path: $0.path, hunks: $0.hunks) }
            + changes.untracked.map { Change.File(path: "\($0.path) (new, untracked)", hunks: $0.hunks) }
        return Change(kind: .stash, title: stash.message, description: "", files: files)
    }
}

extension CompareStore {
    /// The head's changes against the base as the summarizer reads them (M8): its commits' subjects as the
    /// description, and each file's diff since the two forked.
    func changeToExplain() async throws -> Change {
        // Loading again would undo refs the user picked; the view offers Explain once the files are in.
        guard let comparison, let files = comparison.files, let base, let head else {
            throw SummaryError.unavailable(error ?? "The comparison's files haven't loaded yet.")
        }
        let description = comparison.aheadCommits.map { "- \($0.subject)" }.joined(separator: "\n")
        return Change(kind: .branch, title: "\(head.name), compared with \(base.name)", description: description,
                      files: files.map { Change.File(path: $0.path, hunks: $0.hunks) })
    }
}
