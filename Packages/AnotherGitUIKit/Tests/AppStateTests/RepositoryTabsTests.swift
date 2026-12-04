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
    nonisolated static let stashes = "stash@{0}\0\(c)\0\(a) \(b)\01700000400\0WIP on main: aaaaaaa Merge the graph\0"
        + "stash@{1}\0\(b)\0\(a) \(c) \(annotated)\01700000350\0On main: keep this\0"
    nonisolated static let contributorFormat = "--format=%H%x00%aN%x00%aE%x00%at"
    nonisolated static let contributors = "\(a)\0Ada\0ada@example.com\01700000300\n\(b)\0Bo\0bo@example.com\01700000200\n\(c)\0Ada\0ADA@example.com\01700000100\n"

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
            if arguments.contains("stash") {
                return .exited(0, stdout: stashes)
            }
            if arguments.contains(contributorFormat) {
                return .exited(0, stdout: contributors)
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

    /// M8 step 3: Stashes and Contributors read their lists when first shown, and people are told apart by their email,
    /// whatever its case. A reload reads the stashes again, but the contributors, a walk of the whole history, are
    /// counted again only once HEAD has moved, and from the tab rather than inside the load (review).
    @Test func stashesAndContributorsAreReadWhenShownAndAgainOnReload() async throws {
        let head = Mutex(Self.a)
        let runner = Self.runner { arguments in
            arguments.suffix(2) == ["--end-of-options", "HEAD"] ? .exited(0, stdout: head.withLock { $0 } + "\n") : nil
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.load()
        let reads = {
            [runner.commands.count { $0.arguments.contains("stash") }, runner.commands.count { $0.arguments.contains(Self.contributorFormat) }]
        }
        #expect(reads() == [0, 0])

        store.tab = .stashes
        await store.loadTab()
        #expect(store.stashList?.map(\.name) == ["stash@{0}", "stash@{1}"])
        #expect(store.stashList?.map(\.hasUntrackedFiles) == [false, true])
        store.tab = .contributors
        await store.loadTab()
        #expect(store.contributorList?.map(\.name) == ["Ada", "Bo"])
        #expect(store.contributorList?.map(\.commits) == [2, 1])
        #expect(store.contributorList?.first?.newestCommit == Self.a)
        #expect(reads() == [1, 1])

        let reloads = store.reloads
        await store.load()
        #expect(store.reloads == reloads + 1)
        await store.loadTab()
        #expect(reads() == [2, 1])

        head.withLock { $0 = Self.b }
        await store.load()
        await store.loadTab()
        #expect(reads() == [3, 2])
    }

    /// M8 step 7: the Timeline tab reads HEAD's newest commits with their sizes when first shown, and again only once
    /// HEAD has moved, as Contributors does.
    @Test func theTimelineIsReadWhenShownAndAgainOnceHeadMoves() async throws {
        let head = Mutex(Self.a)
        let timeline = "\u{1E}\(Self.a)\0Ada\0ada@example.com\01700000300\0Merge the graph\0\n3\t1\tREADME.md\0"
            + "\u{1E}\(Self.b)\0Bo\0bo@example.com\01700000200\0Topic work\0\n2\t0\tsrc/a.swift\0-\t-\tlogo.png\0"
        let runner = Self.runner { arguments in
            if arguments.suffix(2) == ["--end-of-options", "HEAD"] || arguments.suffix(3) == ["-q", "--verify", "HEAD"] {
                return .exited(0, stdout: head.withLock { $0 } + "\n")
            }
            return arguments.contains("--numstat") && arguments.contains("--use-mailmap") ? .exited(0, stdout: timeline) : nil
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.load()
        let reads = { runner.commands.count { $0.arguments.contains("--numstat") && $0.arguments.contains("--use-mailmap") } }
        #expect(reads() == 0)

        store.tab = .timeline
        await store.loadTab()
        #expect(store.timeline?.map(\.id) == [Self.a, Self.b])
        #expect(store.timeline?.map(\.size) == [ChangeSize(added: 3, deleted: 1, files: 1), ChangeSize(added: 2, deleted: 0, files: 2)])
        #expect(store.timelineIsTruncated == false)
        #expect(runner.commands.last { $0.arguments.contains("--numstat") }?.arguments.contains(String(RepositoryStore.timelineLimit + 1)) == true)

        await store.load()
        await store.loadTab()
        #expect(reads() == 1)
        head.withLock { $0 = Self.b }
        await store.load()
        await store.loadTab()
        #expect(reads() == 2)
    }

    /// M8 step 7: a row per person, the busiest first; past the cap, everyone else shares the last row. Two people
    /// with one name keep a row each, told apart by their email. A dot grows with the square root of its lines.
    @Test func theTimelineGivesTheBusiestPeopleARowEach() {
        func commits(_ name: String, _ email: String, _ count: Int) -> [TimelineCommit] {
            (0..<count).map { TimelineCommit(id: "\(email)-\($0)", authorName: name, authorEmail: email, date: Date(timeIntervalSince1970: Double($0)), subject: "s",
                                             size: ChangeSize(added: 1, deleted: 0, files: 1)) }
        }
        let all = commits("Ada", "ada@example.com", 5) + commits("Ada", "ada@work.example", 4) + commits("Bo", "BO@example.com", 3)
            + commits("Cy", "cy@example.com", 1) + commits("Di", "di@example.com", 1)
        let layout = TimelineLayout(all, maxRows: 4)
        #expect(layout.rows.map(\.title) == ["Ada <ada@example.com>", "Ada <ada@work.example>", "Bo", "2 others"])
        #expect(layout.rows.map(\.commits) == [5, 4, 3, 2])
        #expect(layout.row(of: all[9]) == "Bo")
        #expect(layout.row(of: all[12]) == "2 others")
        #expect(TimelineLayout(all).rows.count == 5)

        // An author git took with an empty email keeps their own row, apart from everyone else's (review).
        let bot = commits("Bot", "", 2)
        let small = TimelineLayout(commits("Ada", "ada@example.com", 3) + bot + commits("Bo", "bo@example.com", 1))
        #expect(small.rows.map(\.title) == ["Ada", "Bot", "Bo"])
        #expect(small.rowIndex(of: bot[0]) == 1)

        // A chart spans from the 1st percentile: one stray 2019 date among 200 recent ones doesn't squeeze the rest.
        let day = 86_400.0
        let recent = (0..<200).map { Date(timeIntervalSince1970: 1_780_000_000 + Double($0) * day) }
        let stray = Date(timeIntervalSince1970: 1_561_000_000)
        #expect(TimelineLayout.span(of: recent + [stray]) == recent[0]...recent[199])
        // Without stray dates, every commit is drawn, the oldest included, however many there are (review).
        let hourly = (0..<150).map { Date(timeIntervalSince1970: 1_780_000_000 + Double($0) * 3_600) }
        #expect(TimelineLayout.span(of: hourly) == hourly[0]...hourly[149])
        #expect(TimelineLayout.span(of: [recent[0]]) == recent[0].addingTimeInterval(-day)...recent[0])

        #expect(TimelineLayout.dotArea(ChangeSize(added: 0, deleted: 0, files: 1)) == 20)
        #expect(TimelineLayout.dotArea(ChangeSize(added: 60, deleted: 40, files: 3)) == 70)
        #expect(TimelineLayout.dotArea(ChangeSize(added: 1_000_000, deleted: 0, files: 9)) == 500)
    }

    /// M8 step 3: the contributors in view share one lookup of their newest commits' authors. One whose newest commit
    /// GitHub doesn't have gets BF-20's pushed commit; one without even that is asked again after the next load, which
    /// a push brings (review). Their answers, for the mapped email, stay out of CR-17's pictures for commit headers,
    /// which are for the email a commit was written with (review).
    @Test func contributorsInViewLookUpTheirPicturesTogether() async throws {
        let pushed = String(repeating: "d", count: 40)
        let pictures = (0...4).map { URL(string: "https://avatars.githubusercontent.com/u/\($0)?s=64")! }
        let person = { (name: String, email: String, commit: String) in
            Contributor(name: name, email: email, commits: 1, newestCommit: commit, newestDate: Date(timeIntervalSince1970: 1_700_000_000))
        }
        let ada = person("Ada", "ada@example.com", Self.a)
        let bo = person("Bo", "Bo@Example.com", Self.b)
        let cy = person("Cy", "cy@example.com", Self.c)
        let dee = person("Dee", "dee@example.com", Self.annotated)
        let deeIsPushed = Mutex(false)
        let batches = Mutex<[[String]]>([])
        let singles = Mutex<[String]>([])
        let runner = Self.runner { arguments in
            if arguments.contains("--author=<cy@example.com>") {
                return .exited(0, stdout: pushed + "\n")
            }
            return arguments.contains("--author=<dee@example.com>") ? .exited(0, stdout: "") : nil
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner), lookUpCommitAuthor: { _, id in
            singles.withLock { $0.append(id) }
            return .user(avatarURL: id == pushed ? pictures[3] : pictures[2])
        }, lookUpCommitAuthors: { _, ids in
            batches.withLock { $0.append(ids.sorted()) }
            let known: [String: CommitAuthor] = [Self.a: .user(avatarURL: pictures[1]), Self.b: .noUser, Self.c: .unknownCommit,
                                                 Self.annotated: deeIsPushed.withLock { $0 } ? .user(avatarURL: pictures[4]) : .unknownCommit]
            return known.filter { ids.contains($0.key) }
        })
        await store.load()

        for contributor in [ada, bo, cy, dee, ada] {
            store.contributorAppeared(contributor)
        }
        try await CompareStoreTests.until { store.contributorAvatars.count == 4 }
        #expect(batches.withLock { $0 } == [[Self.a, Self.b, Self.c, Self.annotated].sorted()])
        #expect(store.contributorAvatars["ada@example.com"] == .some(pictures[1]))
        #expect(store.contributorAvatars["bo@example.com"] == .some(nil))
        #expect(store.contributorAvatars["cy@example.com"] == .some(pictures[3]))
        #expect(store.contributorAvatars["dee@example.com"] == .some(nil))
        #expect(singles.withLock { $0 } == [pushed])

        // Bo's newest commit has no GitHub user, which says nothing of the commits his headers show.
        let commit = Commit(id: String(repeating: "e", count: 40), parents: [], authorName: "Bo", authorEmail: "bo@example.com",
                            authorDate: .now, refs: [], subject: "Later work")
        #expect(await store.authorAvatar(of: commit) == pictures[2])
        #expect(singles.withLock { $0 } == [pushed, commit.id])

        // Dee pushes: the next load asks again, and her picture comes.
        deeIsPushed.withLock { $0 = true }
        await store.load()
        try await CompareStoreTests.until { store.contributorAvatars["dee@example.com"] == .some(pictures[4]) }
        #expect(batches.withLock { $0.last } == [Self.annotated])
        store.contributorAppeared(ada)
        #expect(batches.withLock { $0.count } == 2)
    }

    /// M8 step 3: a contributor's commits are History's `author:` search for their email in angle brackets, so another
    /// email that holds theirs doesn't match too (review); a stash's Explain reads its untracked files as such.
    @Test func aContributorsCommitsAreSearchedAndAStashIsExplained() async throws {
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: Self.runner()))
        await store.load()
        store.tab = .contributors
        store.showCommits(by: Contributor(name: "Bo", email: "bo@example.com", commits: 1, newestCommit: Self.b, newestDate: .now))
        #expect(store.tab == .history)
        #expect(store.search.text == "author:<bo@example.com>")
        #expect(store.search.query?.authors == ["<bo@example.com>"])
        store.search.clear()

        let diffs = FakeCommandRunner { command in
            let arguments = command.arguments
            let isUntracked = arguments.contains("--root")
            let path = isUntracked ? "new.txt" : "a.txt"
            if arguments.contains("--name-status") {
                return .exited(0, stdout: (isUntracked ? "A" : "M") + "\0\(path)\0")
            }
            if arguments.contains("--numstat") {
                return .exited(0, stdout: "1\t0\t\(path)\0")
            }
            return .exited(0, stdout: "diff --git a/\(path) b/\(path)\n--- a/\(path)\n+++ b/\(path)\n@@ -0,0 +1 @@\n+line\n")
        }
        let stash = Stash(name: "stash@{0}", commit: Self.c, parents: [Self.a, Self.b, Self.annotated], date: .now, message: "On main: keep this")
        let change = try await StashStore(stash: stash, repository: Repository(path: "/work/hello"), git: Git(runner: diffs)).changeToExplain()
        #expect(change.kind == .stash)
        #expect(change.title == "On main: keep this")
        #expect(change.files.map(\.path) == ["a.txt", "new.txt (new, untracked)"])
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
        for tab in [RepositoryTab.branches, .tags, .stashes, .worktrees, .contributors] {
            var runs: [Duration] = []
            for _ in 0..<5 {
                let store = RepositoryStore(repository: repository, git: Git(runner: SubprocessRunner()))
                await store.load()
                store.tab = tab
                let started = ContinuousClock.now
                await store.loadTab()
                runs.append(ContinuousClock.now - started)
                counts[tab] = [store.branchInfos?.count, store.tagList?.count, store.stashList?.count, store.worktreeList?.count, store.contributorList?.count]
                    .compactMap(\.self).first
            }
            medians[tab] = runs.sorted()[2]
        }
        for tab in [RepositoryTab.branches, .tags, .stashes, .worktrees, .contributors] {
            print("tabs perf: \(tab.rawValue) \(counts[tab] ?? 0) in \(medians[tab] ?? .zero)")
            // A clone has no stashes; Contributors walks the whole history.
            #expect(tab == .stashes || (counts[tab] ?? 0) > 0)
            #expect(medians[tab] ?? .seconds(9) < (tab == .contributors ? .seconds(3) : .milliseconds(500)))
        }
    }
}
