import Foundation
import GitEngine
import Observation
import Summaries

/// A search of a repository's history (M8): the query as typed, and the commits that match, newest first. A content
/// search (`change:`) runs in windows of commit dates at once, since git works out each diff on one core.
@MainActor
@Observable
public final class HistorySearchStore {
    public struct Progress: Sendable, Equatable {
        public var done: Int
        public var total: Int
    }

    /// What the field holds; it runs when submitted.
    public var text = ""
    /// The search shown; nil shows the graph.
    public private(set) var query: HistoryQuery?
    /// The newest matches first, at most `Git.searchLimit`.
    public private(set) var results: [Commit] = []
    public private(set) var isSearching = false
    /// More commits match than are shown.
    public private(set) var isTruncated = false
    public private(set) var error: String?
    /// The windows searched so far, while a content search runs in several.
    public private(set) var progress: Progress?
    /// Whether Apple Intelligence can turn a question into a search on this Mac.
    public let canAsk: Bool
    public private(set) var isAsking = false
    /// Why the last question didn't become a search.
    public var askProblem: String?

    @ObservationIgnored private let git: Git
    @ObservationIgnored private let makeSearchAsker: @Sendable () throws -> any SearchAsker
    @ObservationIgnored private let partCount: Int
    @ObservationIgnored private let limit: Int
    /// The repository and the graph's walk (ending with `--`) at the time of a search.
    @ObservationIgnored public var source: @MainActor () -> (repository: Repository, walk: [String])? = { nil }
    /// Each walk's windows, read once while the app runs: stale ones still cover every commit.
    @ObservationIgnored private var windowReads: [[String]: Task<[SearchWindow], Never>] = [:]
    @ObservationIgnored private var searching: Task<Void, Never>?
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var parts: [[Commit]] = []
    /// The search stopped before older windows finished, as the newest held enough: those may hold more.
    @ObservationIgnored private var stoppedEarly = false
    @ObservationIgnored private var flushing: Task<Void, Never>?
    /// How often the list takes in what came, so a fast search doesn't redraw it for every commit.
    static let flushInterval = Duration.milliseconds(80)

    public init(git: Git, makeSearchAsker: @escaping @Sendable () throws -> any SearchAsker = { try FoundationSearchAsker() },
                parts: Int = min(8, max(1, ProcessInfo.processInfo.activeProcessorCount)), limit: Int = Git.searchLimit) {
        self.git = git
        self.makeSearchAsker = makeSearchAsker
        partCount = parts
        self.limit = limit
        canAsk = (try? makeSearchAsker()) != nil
    }

    /// Runs the field's query, stopping the one before; an empty query shows the graph again.
    public func submit() {
        let query = HistoryQuery(parsing: text)
        guard !query.isEmpty else {
            clear()
            return
        }
        start(query)
    }

    /// Runs the shown search again, such as once the graph's focus has changed; nothing when none is shown.
    public func rerun() {
        guard let query else { return }
        start(query)
    }

    private func start(_ query: HistoryQuery) {
        searching?.cancel()
        serial += 1
        let serial = serial
        self.query = query
        results = []
        parts = []
        stoppedEarly = false
        isTruncated = false
        error = nil
        progress = nil
        isSearching = true
        searching = Task { [weak self] in
            await self?.run(query, serial: serial)
        }
    }

    /// Stops the search and empties the field.
    public func clear() {
        searching?.cancel()
        serial += 1
        text = ""
        query = nil
        results = []
        parts = []
        stoppedEarly = false
        isSearching = false
        isTruncated = false
        error = nil
        progress = nil
    }

    /// Reads the windows a content search needs while the user types it, when the field is first focused.
    public func prepare() {
        guard let source = source() else { return }
        _ = windows(for: source.walk, in: source.repository)
    }

    /// Turns the field's question into a search, shown in the field to check before it runs.
    public func ask() async {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAsking else { return }
        isAsking = true
        askProblem = nil
        defer { isAsking = false }
        let started = ContinuousClock.now
        do {
            let asked = try await makeSearchAsker().parts(for: question, today: .now)
            let query = HistoryQuery(parsing: asked.text)
            log.notice("search: asked, got \(query.kinds.joined(separator: " "), privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
            guard !query.isEmpty else {
                askProblem = "Apple Intelligence didn't find a search in that question. Try other words, or a qualifier such as author: or change:."
                return
            }
            text = query.text
        } catch {
            log.error("search: asking failed: \(String(describing: error), privacy: .private)")
            askProblem = error.localizedDescription
        }
    }

    private func run(_ query: HistoryQuery, serial: Int) async {
        guard let (repository, walk) = source() else {
            isSearching = false
            return
        }
        let started = ContinuousClock.now
        var windows = [SearchWindow()]
        if query.change != nil {
            windows = await self.windows(for: walk, in: repository).value
        }
        guard serial == self.serial else { return }
        parts = Array(repeating: [], count: windows.count)
        var finished = Set<Int>()
        if windows.count > 1 {
            progress = Progress(done: 0, total: windows.count)
        }
        var first: Duration?
        do {
            for try await event in git.search(query, walk: walk, windows: windows, limit: limit, in: repository) {
                guard serial == self.serial else { return }
                switch event {
                case .found(let commit, let part):
                    parts[part].append(commit)
                    first = first ?? ContinuousClock.now - started
                case .finished(let part):
                    finished.insert(part)
                    progress?.done = finished.count
                }
                scheduleFlush()
                // Once the newest windows that are done hold enough, the older ones can't show.
                if Self.newestDone(parts, finished: finished) >= limit {
                    stoppedEarly = finished.count < parts.count
                    break
                }
            }
        } catch {
            guard serial == self.serial, !Task.isCancelled else { return }
            log.error("search: failed: \(String(describing: error), privacy: .private)")
            self.error = error.localizedDescription
        }
        guard serial == self.serial else { return }
        flush()
        isSearching = false
        progress = nil
        let total = parts.reduce(0) { $0 + $1.count }
        log.notice("""
            search: \(query.kinds.joined(separator: " "), privacy: .public) found \(total, privacy: .public) in \
            \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms, first after \(first.map { Int($0 / .milliseconds(1)) } ?? -1, privacy: .public) ms, \
            parts \(windows.count, privacy: .public)
            """)
    }

    /// How many commits the newest windows hold, counting up to the first one still running.
    static func newestDone(_ parts: [[Commit]], finished: Set<Int>) -> Int {
        var count = 0
        for (part, commits) in parts.enumerated() {
            guard finished.contains(part) else { break }
            count += commits.count
        }
        return count
    }

    private func scheduleFlush() {
        guard flushing == nil else { return }
        flushing = Task { [weak self] in
            try? await Task.sleep(for: Self.flushInterval)
            self?.flush()
        }
    }

    private func flush() {
        flushing?.cancel()
        flushing = nil
        let all = parts.joined()
        results = Array(all.prefix(limit))
        isTruncated = stoppedEarly || all.count > limit || parts.contains { $0.count >= limit }
    }

    private func windows(for walk: [String], in repository: Repository) -> Task<[SearchWindow], Never> {
        if let read = windowReads[walk] {
            return read
        }
        let git = git
        let parts = partCount
        let read = Task {
            let started = ContinuousClock.now
            do {
                let windows = try await git.searchWindows(walk, parts: parts, in: repository)
                log.notice("search: read \(windows.count, privacy: .public) windows in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
                return windows
            } catch {
                log.error("search: reading windows failed: \(String(describing: error), privacy: .private)")
                return [SearchWindow()]
            }
        }
        windowReads[walk] = read
        return read
    }
}

extension RepositoryStore {
    /// The graph's walk, or every branch's before the graph has loaded.
    var searchSource: (repository: Repository, walk: [String])? {
        guard let info else { return nil }
        return (info.repository, walk ?? Git.allWalk(info))
    }
}
