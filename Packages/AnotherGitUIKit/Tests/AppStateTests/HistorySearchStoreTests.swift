import Foundation
import GitEngine
import Shell
import Summaries
import Synchronization
import Testing
@testable import AppState

/// Answers every question with the same parts.
struct FixedAsker: SearchAsker {
    let answer: SearchParts

    func parts(for question: String, today: Date) async throws -> SearchParts {
        answer
    }
}

@MainActor
@Suite struct HistorySearchStoreTests {
    nonisolated static func record(_ id: String, _ subject: String, date: Int) -> String {
        "\(id)\0\0Ada\0ada@example.com\0\(date)\0\0\(subject)"
    }

    /// 3,000 commits dated 0…2999, in three windows told apart by their bounds: the newest has only a start, the oldest
    /// only an end. The newest finds A and B, the middle one C, the oldest D; `holdNewest` keeps the newest back until
    /// `gate` opens.
    nonisolated static func runner(gate: Gate? = nil, holdNewest: Bool = false, holdOldest: Bool = false) -> FakeCommandRunner {
        FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains("rev-list") {
                return .exited(0, stdout: (0..<3_000).map { "\($0) \(String(repeating: "0", count: 40))" }.joined(separator: "\n") + "\n")
            }
            let since = arguments.contains { $0.hasPrefix("--since-as-filter=") }
            let until = arguments.contains { $0.hasPrefix("--min-age=") }
            if since && !until {
                if holdNewest {
                    await gate?.wait()
                }
                return .exited(0, stdout: [record("a", "A", date: 2_500), record("b", "B", date: 2_100)].joined(separator: "\0"))
            }
            if since && until {
                return .exited(0, stdout: record("c", "C", date: 1_500))
            }
            if until {
                if holdOldest {
                    await gate?.wait()
                }
                return .exited(0, stdout: record("d", "D", date: 10))
            }
            if arguments.contains("--grep=broken") {
                return .exited(128, stderr: "fatal: bad revision")
            }
            return .exited(0, stdout: [record("a", "A", date: 2_500), record("c", "C", date: 1_500)].joined(separator: "\0"))
        }
    }

    func store(_ runner: FakeCommandRunner, limit: Int = Git.searchLimit, asker: (any SearchAsker)? = nil) -> HistorySearchStore {
        let store = HistorySearchStore(git: Git(runner: runner), makeSearchAsker: {
            guard let asker else { throw SummaryError.unavailable("No model in this test.") }
            return asker
        }, parts: 3, limit: limit)
        store.source = { (Repository(path: "/work/hello"), ["--branches", "--remotes", "--"]) }
        return store
    }

    func finished(_ store: HistorySearchStore) async {
        for _ in 0..<500 where store.isSearching {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Windows that finish out of order still list newest first; the dates are read once for every content search.
    @Test func aContentSearchRunsInWindowsAndListsThemNewestFirst() async {
        let gate = Gate()
        let runner = Self.runner(gate: gate, holdNewest: true)
        let store = store(runner)
        store.text = "change:needle"
        store.submit()
        for _ in 0..<200 where store.results.map(\.subject) != ["C", "D"] {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.results.map(\.subject) == ["C", "D"])
        #expect(store.progress == HistorySearchStore.Progress(done: 2, total: 3))
        await gate.open()
        await finished(store)
        #expect(store.results.map(\.subject) == ["A", "B", "C", "D"])
        #expect(store.progress == nil)
        #expect(!store.isTruncated)

        store.text = "change:/hay[a-z]+/"
        store.submit()
        await finished(store)
        #expect(runner.commands.count { $0.arguments.contains("rev-list") } == 1)
    }

    /// Once the newest windows that are done hold enough commits, the older ones can't show, so the search stops.
    @Test func aSearchStopsOnceTheNewestWindowsHoldEnough() async {
        let gate = Gate()
        let store = store(Self.runner(gate: gate, holdOldest: true), limit: 2)
        store.text = "change:needle"
        store.submit()
        await finished(store)
        #expect(!store.isSearching)
        #expect(store.results.map(\.subject) == ["A", "B"])
        #expect(store.isTruncated)

        // Two windows together hold just enough, neither at its own cap: the older one may still hold more.
        let exact = self.store(Self.runner(gate: gate, holdOldest: true), limit: 3)
        exact.text = "change:needle"
        exact.submit()
        await finished(exact)
        #expect(exact.results.map(\.subject) == ["A", "B", "C"])
        #expect(exact.isTruncated)
        await gate.open()
    }

    /// Once the graph's focus changes, the shown search runs again over what the graph now shows.
    @Test func rerunningSearchesTheGraphsNewWalk() async {
        let runner = Self.runner()
        let store = store(runner)
        store.text = "needle"
        store.submit()
        await finished(store)
        store.source = { (Repository(path: "/work/hello"), ["refs/heads/feat/x", "--"]) }
        store.text = "edited, not run"
        store.rerun()
        #expect(store.query == HistoryQuery(words: ["needle"]))
        await finished(store)
        #expect(runner.commands.last?.arguments.suffix(2) == ["refs/heads/feat/x", "--"])
        #expect(runner.commands.last?.arguments.contains("--grep=needle") == true)
        #expect(store.results.map(\.subject) == ["A", "C"])

        store.clear()
        store.rerun()
        #expect(store.query == nil)
    }

    @Test func aMessageSearchWalksOnceWithoutReadingDates() async {
        let runner = Self.runner()
        let store = store(runner)
        store.text = "needle author:ada"
        store.submit()
        #expect(store.query == HistoryQuery(words: ["needle"], authors: ["ada"]))
        await finished(store)
        #expect(store.results.map(\.subject) == ["A", "C"])
        #expect(store.progress == nil)
        #expect(!runner.commands.contains { $0.arguments.contains("rev-list") })
        #expect(runner.commands.count == 1)
    }

    @Test func clearingShowsTheGraphAgain() async {
        let store = store(Self.runner())
        store.text = "needle"
        store.submit()
        await finished(store)
        store.clear()
        #expect(store.query == nil)
        #expect(store.results.isEmpty)
        #expect(store.text.isEmpty)

        store.text = "   "
        store.submit()
        #expect(store.query == nil)
    }

    @Test func aFailedSearchSaysWhy() async {
        let store = store(Self.runner())
        store.text = "broken"
        store.submit()
        await finished(store)
        #expect(store.error?.contains("fatal: bad revision") == true)
        #expect(store.results.isEmpty)
    }

    /// The model's search goes in the field to check, and doesn't run yet.
    @Test func askingTurnsAQuestionIntoASearch() async {
        let store = store(Self.runner(), asker: FixedAsker(answer: SearchParts(change: "merge_commit_sha")))
        #expect(store.canAsk)
        store.text = "when did we drop the merge_commit_sha field"
        await store.ask()
        #expect(store.text == "change:merge_commit_sha")
        #expect(store.query == nil)
        #expect(store.askProblem == nil)

        let lost = self.store(Self.runner(), asker: FixedAsker(answer: SearchParts()))
        lost.text = "why"
        await lost.ask()
        #expect(lost.text == "why")
        #expect(lost.askProblem != nil)
        #expect(!self.store(Self.runner()).canAsk)
    }
}

/// Opt-in: `AGUI_LIVE=1 swift test --package-path Packages/AnotherGitUIKit --filter SearchQuestionLiveTests`.
/// Apple Intelligence on this Mac turns questions into searches the history view reads.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE"] == "1"))
struct SearchQuestionLiveTests {
    @Test(arguments: [
        ("when did we drop the merge_commit_sha field", ["change"]),
        ("commits by Junio about bloom filters", ["message", "author"]),
        ("what changed in builtin/log.c last month", ["file", "after"]),
        ("who fixed the startup crash", ["message"]),
    ])
    func appleIntelligenceWritesASearch(question: String, kinds: [String]) async throws {
        let started = ContinuousClock.now
        let parts = try await FoundationSearchAsker().parts(for: question, today: .now)
        let query = HistoryQuery(parsing: parts.text)
        print("SEARCH \(question) → \(parts.text) (\(query.kinds)) in \(ContinuousClock.now - started)")
        #expect(Set(kinds).isSubset(of: query.kinds))
    }
}
