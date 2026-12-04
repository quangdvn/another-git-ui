import Foundation
import GitEngine
import GitHubAPI
import Shell
import Summaries
import Synchronization
import Testing
@testable import AppState

/// Answers its first prompt once `gates[0]` opens, its second once `gates[1]` does.
final class GatedModel: TextModel {
    let contextSize = 8_192
    let name = "Fake model"
    let gates: [Gate]
    private let calls = Mutex(0)

    init(gates: [Gate]) {
        self.gates = gates
    }

    var count: Int {
        calls.withLock { $0 }
    }

    func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String {
        let call = calls.withLock { calls in
            calls += 1
            return calls
        }
        await gates[call - 1].wait()
        return "- Answer \(call).\n"
    }
}

@MainActor
@Suite struct RepositoryTabsTests {
    nonisolated static let a = String(repeating: "a", count: 40)
    nonisolated static let b = String(repeating: "b", count: 40)
    nonisolated static let c = String(repeating: "c", count: 40)
    nonisolated static let annotated = String(repeating: "7", count: 40)

    nonisolated static let branchInfos = [
        "refs/heads/main\0*\0origin/main\0\0/work/hello\0\(a)\01700000300\0Ada\0Merge the graph",
        "refs/heads/topic\0 \0origin/topic\0ahead 2\0\0\(b)\01700000200\0Ada\0Topic work",
        "refs/remotes/origin/HEAD\0 \0\0\0\0\(a)\01700000300\0Ada\0Merge the graph",
        "refs/remotes/origin/main\0 \0\0\0\0\(a)\01700000300\0Ada\0Merge the graph",
        "refs/remotes/origin/stacked\0 \0\0\0\0\(c)\01700000100\0Bo\0Stack on topic",
    ].map { $0 + "\n" }.joined()
    nonisolated static let tags = "v2\0tag\0\(annotated)\0commit\0\(a)\01700000300\0Release two\n" + "v1\0commit\0\(b)\0\0\01700000100\0Topic work\n"
    nonisolated static let worktrees = "worktree /work/hello\0HEAD \(a)\0branch refs/heads/main\0\0worktree /work/hello-review\0HEAD \(b)\0detached\0\0"

    /// github.com/octo/hello at `/work/hello` on main, whose `topic` tracks `origin/topic`. The tabs' reads answer with
    /// the lists above, unless `override` answers first.
    static func runner(override: (@Sendable ([String]) throws -> CommandOutput?)? = nil) -> FakeCommandRunner {
        let repository = RepositoriesStoreTests.gitHubRepository(
            head: "main", branches: "refs/heads/main\0*\0refs/remotes/origin/main\nrefs/heads/topic\0 \0refs/remotes/origin/topic\n",
            refs: ["HEAD -> refs/heads/main, refs/remotes/origin/main"]
        )
        return FakeCommandRunner { command in
            let arguments = command.arguments
            if let output = try override?(arguments) {
                return output
            }
            if arguments.contains(where: { $0.contains("%(authorname)") }) {
                return .exited(0, stdout: branchInfos)
            }
            if arguments.contains(where: { $0.contains("%(contents:subject)") }) {
                return .exited(0, stdout: tags)
            }
            if arguments.contains("worktree") {
                return .exited(0, stdout: worktrees)
            }
            return try await repository.run(command)
        }
    }

    /// How often the Branches, Tags and Worktrees lists were read.
    static func reads(_ runner: FakeCommandRunner) -> [Int] {
        let commands = runner.commands.map(\.arguments)
        return [
            commands.count { $0.contains { $0.contains("%(authorname)") } },
            commands.count { $0.contains { $0.contains("%(contents:subject)") } },
            commands.count { $0.contains("worktree") },
        ]
    }

    /// M8: a tab reads its list the first time it's shown, not before and not again; a reload reads again the lists
    /// already read.
    @Test func eachTabReadsItsListWhenFirstShownAndAgainOnReload() async throws {
        let runner = Self.runner()
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.load()
        #expect(Self.reads(runner) == [0, 0, 0])

        for tab in [RepositoryTab.tags, .history, .tags] {
            store.tab = tab
            await store.loadTab()
        }
        #expect(Self.reads(runner) == [0, 1, 0])
        #expect(store.tagList?.map(\.name) == ["v2", "v1"])
        #expect(store.tagList?.map(\.message) == ["Release two", nil])
        #expect(store.tagList?.map(\.commit) == [Self.a, Self.b])

        store.tab = .branches
        await store.loadTab()
        #expect(store.branchInfos?.map(\.ref.name) == ["main", "topic", "origin/main", "origin/stacked"])
        #expect(store.branchInfos?.first?.worktree == "/work/hello")
        store.tab = .worktrees
        await store.loadTab()
        #expect(store.worktreeList?.map(\.path) == ["/work/hello", "/work/hello-review"])
        #expect(Self.reads(runner) == [1, 1, 1])

        await store.load()
        #expect(Self.reads(runner) == [2, 2, 2])
    }

    /// M8 review: a change git makes while a reload reads the tabs' lists again still brings another load (BF-11),
    /// rather than leaving the graph as it was until the next change.
    @Test func aChangeWhileTheTabsAreReadAgainIsNotLost() async throws {
        let gate = Gate()
        let holds = Mutex(false)
        let base = Self.runner()
        let runner = FakeCommandRunner { command in
            if command.arguments.contains(where: { $0.contains("%(authorname)") }), holds.withLock({ $0 }) {
                await gate.wait()
            }
            return try await base.run(command)
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.appeared()
        store.tab = .branches
        await store.loadTab()
        let loads = { runner.commands.count { $0.arguments.contains("--show-toplevel") } }
        let branchReads = { runner.commands.count { $0.arguments.contains { $0.contains("%(authorname)") } } }
        let before = loads()

        holds.withLock { $0 = true }
        let reloading = Task { await store.load() }
        try await CompareStoreTests.until { branchReads() == 2 }
        await store.gitChanged()
        holds.withLock { $0 = false }
        await gate.open()
        await reloading.value

        #expect(loads() == before + 2)
        #expect(branchReads() == 3)
        #expect(!store.isStale)
    }

    /// M8: a list that can't be read says why in its tab, until it's read; a read stopped by leaving the tab isn't a
    /// problem, and the list is read when the tab is next shown.
    @Test func aTabThatCantBeReadSaysWhyAndAStoppedReadIsNoProblem() async throws {
        let failing = Mutex(true)
        let runner = Self.runner { arguments in
            if arguments.contains("worktree"), failing.withLock({ $0 }) {
                return .exited(128, stderr: "fatal: this operation must be run in a work tree")
            }
            if arguments.contains(where: { $0.contains("%(authorname)") }), failing.withLock({ $0 }) {
                throw CancellationError()
            }
            return nil
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.load()

        store.tab = .worktrees
        await store.loadTab()
        #expect(store.worktreeList == nil)
        #expect(store.tabProblems[.worktrees]?.isEmpty == false)

        store.tab = .branches
        await store.loadTab()
        #expect(store.branchInfos == nil)
        #expect(store.tabProblems[.branches] == nil)
        #expect(store.error == nil)

        failing.withLock { $0 = false }
        await store.loadTab()
        #expect(store.branchInfos?.count == 4)
        store.tab = .worktrees
        await store.loadTab()
        #expect(store.worktreeList?.count == 2)
        #expect(store.tabProblems.isEmpty)
    }

    /// M8: the tags that come into view about together share one lookup, each tag is looked up once, and one whose
    /// lookup failed is looked up again when it next comes into view.
    @Test func releasesAreLookedUpTogetherOnceForTheTagsInView() async throws {
        let release = ReleaseSummary(name: "Two", url: URL(string: "https://github.com/octo/hello/releases/tag/v2")!, isLatest: true)
        let batches = Mutex<[[String]]>([])
        let fails = Mutex(false)
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: Self.runner()), lookUpReleases: { gitHub, tags in
            #expect(gitHub == GitHubRepository(host: "github.com", owner: "octo", name: "hello"))
            batches.withLock { $0.append(tags.sorted()) }
            if fails.withLock({ $0 }) {
                throw URLError(.timedOut)
            }
            return tags.contains("v2") ? ["v2": release] : [:]
        })
        await store.load()

        store.tagAppeared("v2")
        store.tagAppeared("v1")
        store.tagAppeared("v2")
        try await CompareStoreTests.until { store.releases.count == 2 }
        #expect(batches.withLock { $0 } == [["v1", "v2"]])
        #expect(store.releases["v2"] == .some(release))
        #expect(store.releases.index(forKey: "v1") != nil && store.releases["v1"]! == nil)

        store.tagAppeared("v1")
        fails.withLock { $0 = true }
        store.tagAppeared("v0")
        try await CompareStoreTests.until { batches.withLock { $0.count } == 2 && store.releasing == nil }
        #expect(batches.withLock { $0.last } == ["v0"])
        #expect(store.releases.index(forKey: "v0") == nil)

        fails.withLock { $0 = false }
        store.tagAppeared("v0")
        try await CompareStoreTests.until { store.releases.index(forKey: "v0") != nil }
        #expect(batches.withLock { $0.count } == 3)
    }

    /// M8: the branch rows in view share one pull request lookup, a branch of another remote isn't looked up, and
    /// Compare puts a branch against its open pull request's base when that isn't the default branch.
    @Test func branchRowsLookUpTheirPullRequestsTogetherAndCompareWithTheirBase() async throws {
        func pullRequest(_ number: Int, _ state: BranchPullRequest.State, base: String) -> BranchPullRequest {
            BranchPullRequest(number: number, title: "PR \(number)", url: URL(string: "https://github.com/octo/hello/pull/\(number)")!, state: state, base: base)
        }
        let known: [String: BranchPullRequests.Branch] = [
            "stacked": .init(isOnGitHub: true, pullRequest: pullRequest(9, .draft, base: "topic")),
            "old": .init(isOnGitHub: true, pullRequest: pullRequest(5, .merged, base: "topic")),
            "topic": .init(isOnGitHub: true, pullRequest: pullRequest(8, .open, base: "main")),
            "main": .init(isOnGitHub: true),
        ]
        let asked = Mutex<[[String]]>([])
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: Self.runner()), lookUpBranchPullRequests: { _, names in
            asked.withLock { $0.append(names.sorted()) }
            return BranchPullRequests(defaultBranch: "main", branches: known.filter { names.contains($0.key) })
        })
        await store.load()
        let atLoad = asked.withLock { $0.count }

        let stacked = Ref(kind: .remoteBranch, name: "origin/stacked")
        let old = Ref(kind: .remoteBranch, name: "origin/old")
        let topic = Ref(kind: .branch, name: "topic")
        for ref in [stacked, old, topic, Ref(kind: .remoteBranch, name: "upstream/stacked"), stacked] {
            store.branchAppeared(ref)
        }
        try await CompareStoreTests.until { store.pullRequest(of: topic) != nil }
        #expect(asked.withLock { Array($0.dropFirst(atLoad)) } == [["old", "stacked", "topic"]])
        #expect(store.pullRequest(of: stacked)?.number == 9)

        #expect(store.compareBase(of: stacked) == Ref(kind: .remoteBranch, name: "origin/topic"))
        // A merged pull request's base no longer matters; an open one into the default branch uses the default.
        #expect(store.compareBase(of: old) == nil)
        #expect(store.compareBase(of: topic) == nil)
    }

    /// M8: Compare opened from a branch starts with that branch and its base, Explain reads the head's changes, and a
    /// summary for refs no longer compared never lands, even after a newer one.
    @Test func aPresetComparisonExplainsItsHeadAndAResetRunCantLandLater() async throws {
        let gates = [Gate(), Gate()]
        let model = GatedModel(gates: gates)
        let store = CompareStore(repository: Repository(path: "/work/hello"), git: Git(runner: CompareStoreTests.repository()),
                                 base: Ref(kind: .tag, name: "v1"), head: Ref(kind: .branch, name: "feature"), makeTextModel: { model })
        await store.load()
        #expect(store.base == Ref(kind: .tag, name: "v1"))
        #expect(store.head == Ref(kind: .branch, name: "feature"))
        #expect(store.comparison?.files?.map(\.path) == ["tag.txt"])

        store.explanation.start()
        try await CompareStoreTests.until { model.count == 1 }
        await store.choose(base: Ref(kind: .branch, name: "main"))
        #expect(store.explanation.state == .idle)
        #expect(store.comparison?.files?.map(\.path) == ["notes.txt"])

        store.explanation.start()
        try await CompareStoreTests.until { model.count == 2 }
        await gates[1].open()
        try await CompareStoreTests.until { !store.explanation.isWorking }
        await gates[0].open()
        try await Task.sleep(for: .milliseconds(100))
        guard case .done(let summary, _) = store.explanation.state else {
            Issue.record("Expected a summary, got \(store.explanation.state)")
            return
        }
        #expect(summary.contains("Answer 2"))
    }
}

/// Opt-in: `AGUI_GIT_PERF_REPO=<a git/git clone> swift test --filter RepositoryTabsPerformanceTests`. Each tab's first
/// load through the store, as the app logs it ("tabs: …"), the median of five.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] != nil))
struct RepositoryTabsPerformanceTests {
    @Test func eachTabsFirstLoadStaysQuick() async throws {
        let repository = Repository(path: ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] ?? "")
        var medians: [RepositoryTab: Duration] = [:]
        var counts: [RepositoryTab: Int] = [:]
        for tab in [RepositoryTab.branches, .tags, .worktrees] {
            var runs: [Duration] = []
            for _ in 0..<5 {
                let store = RepositoryStore(repository: repository, git: Git(runner: SubprocessRunner()))
                await store.load()
                store.tab = tab
                let started = ContinuousClock.now
                await store.loadTab()
                runs.append(ContinuousClock.now - started)
                counts[tab] = [store.branchInfos?.count, store.tagList?.count, store.worktreeList?.count].compactMap(\.self).first
            }
            medians[tab] = runs.sorted()[2]
        }
        for tab in [RepositoryTab.branches, .tags, .worktrees] {
            print("tabs perf: \(tab.rawValue) \(counts[tab] ?? 0) in \(medians[tab] ?? .zero)")
            #expect((counts[tab] ?? 0) > 0)
            #expect(medians[tab] ?? .seconds(1) < .milliseconds(500))
        }
    }
}
