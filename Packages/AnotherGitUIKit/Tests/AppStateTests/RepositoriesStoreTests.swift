import Foundation
import GHAuth
import GitEngine
import GitHubAPI
import Shell
import Synchronization
import Testing
@testable import AppState

@MainActor
@Suite struct RepositoriesStoreTests {
    /// One suite per test, emptied first, so test runs don't pile up files in ~/Library/Preferences.
    static func defaults(_ test: String) throws -> UserDefaults {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.RepositoriesStore.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// Answers like git for a worktree at `/work/hello` (opened from a subfolder), and like a plain folder elsewhere.
    static let runner = FakeCommandRunner { command in
        let arguments = command.arguments
        guard arguments.starts(with: ["-C", "/work/hello"]) || arguments.starts(with: ["-C", "/work/hello/Sources"]) else {
            return .exited(128, stderr: "fatal: not a git repository (or any of the parent directories): .git")
        }
        if arguments.contains("--show-toplevel") {
            return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
        }
        if arguments.contains("symbolic-ref") {
            return .exited(0, stdout: "main\n")
        }
        if arguments.contains("--verify") {
            return .exited(0, stdout: "0123456789abcdef0123456789abcdef01234567\n")
        }
        return .exited(1)
    }

    @Test func linksEachRepositoryOnceAndRemembersThem() async throws {
        let defaults = try Self.defaults(#function)
        let git = Git(runner: Self.runner)

        let store = RepositoriesStore(git: git, defaults: defaults)
        let added = await store.add(URL(fileURLWithPath: "/work/hello/Sources"))
        await store.add(URL(fileURLWithPath: "/work/hello"))

        #expect(added == Repository(path: "/work/hello"))
        #expect(store.repositories == [Repository(path: "/work/hello")])
        #expect(RepositoriesStore(git: git, defaults: defaults).repositories == [Repository(path: "/work/hello")])

        store.remove(Repository(path: "/work/hello"))
        #expect(RepositoriesStore(git: git, defaults: defaults).repositories.isEmpty)
    }

    @Test func aFolderThatIsNotARepositoryIsExplained() async throws {
        let defaults = try Self.defaults(#function)
        let store = RepositoriesStore(git: Git(runner: Self.runner), defaults: defaults)

        let added = await store.add(URL(fileURLWithPath: "/work/notes"))

        #expect(added == nil)
        #expect(store.repositories.isEmpty)
        #expect(store.addError == "/work/notes isn't a git repository. Choose the folder that contains its .git folder.")
    }

    /// CR-06: pins keep the order they were made in, survive a relaunch, and go with their repository.
    @Test func keepsPinsInOrderAndDropsThemWithTheirRepository() throws {
        let defaults = try Self.defaults(#function)
        let git = Git(runner: Self.runner)
        let repositories = ["/work/a", "/work/b", "/work/c"].map { Repository(path: $0) }
        defaults.set(try JSONEncoder().encode(repositories), forKey: SettingsKey.repositories)

        let store = RepositoriesStore(git: git, defaults: defaults)
        store.setPinned(true, repositories[2])
        store.setPinned(true, repositories[0])
        store.setPinned(true, repositories[2])
        #expect(store.pinned == [repositories[2], repositories[0]])

        let relaunched = RepositoriesStore(git: git, defaults: defaults)
        #expect(relaunched.pinned == [repositories[2], repositories[0]])
        relaunched.remove(repositories[2])
        relaunched.setPinned(false, repositories[0])
        #expect(relaunched.pinned.isEmpty)
        #expect(RepositoriesStore(git: git, defaults: defaults).pinned.isEmpty)
    }

    /// CR-05: folded sidebar groups stay folded after a relaunch.
    @Test func remembersFoldedGroups() throws {
        let defaults = try Self.defaults(#function)
        let git = Git(runner: Self.runner)
        let octo = RepositoryGroup.Kind.account(AccountID(host: "github.com", login: "octo"))

        let store = RepositoriesStore(git: git, defaults: defaults)
        store.setCollapsed(true, octo)
        store.setCollapsed(true, .localOnly)
        store.setCollapsed(false, .localOnly)

        let relaunched = RepositoriesStore(git: git, defaults: defaults)
        #expect(relaunched.isCollapsed(octo))
        #expect(!relaunched.isCollapsed(.localOnly))
        #expect(!relaunched.isCollapsed(.account(AccountID(host: "github.com", login: "octo-work"))))
    }

    /// CR-09: while tracked files have changes, a switch is refused and `git switch` never runs.
    @Test func aSwitchIsRefusedWhileTrackedFilesHaveChanges() async throws {
        let runner = FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains("--show-toplevel") {
                return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
            }
            if arguments.contains("symbolic-ref") {
                return .exited(0, stdout: "main\n")
            }
            if arguments.contains("--verify") {
                return .exited(0, stdout: "0123456789abcdef0123456789abcdef01234567\n")
            }
            if arguments.contains("for-each-ref") {
                return .exited(0, stdout: "refs/heads/main\0*\0refs/remotes/origin/main\nrefs/heads/feature\0 \0\n")
            }
            if arguments.contains("status") {
                return .exited(0, stdout: "1 .M N... 100644 100644 100644 0123 0123 notes.txt\0")
            }
            // The history, the remotes and the rest: nothing.
            return .exited(0)
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.load()
        let feature = try #require(store.branches?.local.last)
        #expect(feature == Ref(kind: .branch, name: "feature"))

        await store.switchBranch(to: feature)

        #expect(store.switchProblem == .uncommittedChanges(branch: "feature"))
        #expect(!runner.commands.contains { $0.arguments.contains("switch") })
    }

    /// `/work/hello` on main, whose linear history has `count` commits, served as `log -n … --skip=…` asks.
    static func history(count: Int) -> FakeCommandRunner {
        FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains("--show-toplevel") {
                return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
            }
            if arguments.contains("symbolic-ref") {
                return .exited(0, stdout: "main\n")
            }
            if arguments.contains("--verify") {
                return .exited(0, stdout: String(format: "%040x", 1) + "\n")
            }
            if arguments.contains("log"), let flag = arguments.firstIndex(of: "-n"), let limit = Int(arguments[flag + 1]) {
                let skip = arguments.first { $0.hasPrefix("--skip=") }.flatMap { Int($0.dropFirst("--skip=".count)) } ?? 0
                let commits = (skip..<min(count, skip + limit)).map { index in
                    let parent = index + 1 < count ? String(format: "%040x", index + 2) : ""
                    return [String(format: "%040x", index + 1), parent, "Ada", "ada@example.com", "1700000000", "", "commit \(index)"].joined(separator: "\0")
                }
                return .exited(0, stdout: commits.map { $0 + "\0" }.joined())
            }
            return .exited(0)
        }
    }

    /// BF-11: a change while the view is hidden marks the store stale, and showing it reloads it once; while it's shown,
    /// a change reloads it at once.
    @Test func aChangeWhileHiddenReloadsOnceWhenShown() async {
        let runner = Self.history(count: 3)
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        let loads = { runner.commands.count { $0.arguments.contains("log") } }
        await store.appeared()
        #expect(loads() == 1)

        store.disappeared()
        await store.gitChanged()
        await store.gitChanged()
        #expect(loads() == 1)
        #expect(store.isStale)

        await store.appeared()
        await store.appeared()
        #expect(loads() == 2)
        #expect(!store.isStale)

        await store.gitChanged()
        #expect(loads() == 3)
    }

    /// BF-11: a reload keeps as many commits as were loaded, so the selected one stays in the list.
    @Test func aReloadKeepsTheCommitsLoaded() async {
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: Self.history(count: 1_200)))
        await store.appeared()
        await store.loadMore()
        #expect(store.rows.count == 1_000)

        await store.gitChanged()

        #expect(store.rows.count == 1_000)
        #expect(store.hasMore)
    }

    /// `/work/hello` with a linear history of `count` commits, where HEAD is the commit at `head` in the walk, such as a
    /// branch behind newer remote work (M7). Commit `n` (from 0) has the ID `n + 1` in hex.
    static func history(count: Int, head: Int) -> FakeCommandRunner {
        let id: @Sendable (Int) -> String = { String(format: "%040x", $0 + 1) }
        return FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains("--show-toplevel") {
                return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
            }
            if arguments.contains("symbolic-ref") {
                return arguments.last == "HEAD" ? .exited(0, stdout: "main\n") : .exited(1)
            }
            if arguments.contains("--verify"), let revision = arguments.last {
                if revision == "HEAD" || revision == "refs/heads/main" {
                    return .exited(0, stdout: id(head) + "\n")
                }
                if revision.hasSuffix("^{commit}"), let index = (0..<count).first(where: { "\(id($0))^{commit}" == revision }) {
                    return .exited(0, stdout: id(index) + "\n")
                }
                return .exited(1)
            }
            if arguments.contains("rev-list") {
                return .exited(0, stdout: (0..<count).map { id($0) + "\n" }.joined())
            }
            if arguments.contains("log"), let flag = arguments.firstIndex(of: "-n"), let limit = Int(arguments[flag + 1]) {
                let skip = arguments.first { $0.hasPrefix("--skip=") }.flatMap { Int($0.dropFirst("--skip=".count)) } ?? 0
                let commits = (skip..<min(count, skip + limit)).map { index in
                    [id(index), index + 1 < count ? id(index + 1) : "", "Ada", "ada@example.com", "1700000000", "", "commit \(index)"].joined(separator: "\0")
                }
                return .exited(0, stdout: commits.map { $0 + "\0" }.joined())
            }
            return .exited(0)
        }
    }

    /// M7 (F16): HEAD 800 commits down opens selected: one walk finds it, and one more `log` loads past it.
    @Test func theGraphOpensAtHeadEvenPastTheFirstPage() async {
        let runner = Self.history(count: 1_200, head: 800)
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))

        await store.appeared()

        #expect(store.jump == GraphJump(commitID: String(format: "%040x", 801), serial: 1))
        #expect(store.rows.count == 800 + 1 + RepositoryStore.jumpMargin)
        #expect(store.rows[800].id == String(format: "%040x", 801))
        #expect(store.hasMore)
        #expect(runner.commands.count { $0.arguments.contains("rev-list") && $0.arguments.contains("--topo-order") } == 1)
        #expect(runner.commands.count { $0.arguments.contains("log") } == 2)
        #expect(store.jumpLoading == nil && store.jumpProblem == nil)
        #expect(store.defaultBranchName == "main")
    }

    /// A commit already loaded needs no walk; one nothing names says so and leaves the last jump where it was.
    @Test func jumpsWithinTheLoadedPagesAndToNothing() async {
        let runner = Self.history(count: 600, head: 0)
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.appeared()
        #expect(store.jump?.serial == 1)

        await store.jump(to: .revision(String(format: "%040x", 11)))
        #expect(store.jump == GraphJump(commitID: String(format: "%040x", 11), serial: 2, byUser: true))
        #expect(!runner.commands.contains { $0.arguments.contains("rev-list") && $0.arguments.contains("--topo-order") })

        await store.jump(to: .revision("nope"))
        #expect(store.jump?.serial == 2)
        #expect(store.jumpProblem?.message.hasPrefix("No commit is named") == true)
    }

    /// M7: without an upstream, the fix is tracking the remote's branch when it's there, else pushing it first. A branch
    /// name may hold `$`, so the command is quoted for pasting into a shell.
    @Test(arguments: [true, false])
    func aMissingUpstreamComesWithItsFix(remoteHasBranch: Bool) async {
        let id = String(format: "%040x", 1)
        let runner = FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains("--show-toplevel") {
                return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
            }
            if arguments.contains("symbolic-ref") {
                return arguments.last == "HEAD" ? .exited(0, stdout: "feat/$x\n") : .exited(1)
            }
            if arguments.contains("--get-regexp") {
                return .exited(0, stdout: "remote.origin.url\nhttps://github.com/octo/hello.git\0")
            }
            if arguments.contains("--verify"), let revision = arguments.last {
                return revision == "HEAD" || (remoteHasBranch && revision == "refs/remotes/origin/feat/$x") ? .exited(0, stdout: id + "\n") : .exited(1)
            }
            if arguments.contains("log") {
                return .exited(0, stdout: [id, "", "Ada", "ada@example.com", "1700000000", "", "one"].joined(separator: "\0") + "\0")
            }
            return .exited(0)
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.appeared()

        await store.jump(to: .upstream)

        #expect(store.jumpProblem?.command == (remoteHasBranch ? "git branch '--set-upstream-to=origin/feat/$x'" : "git push -u origin 'feat/$x'"))
        #expect(store.jump?.serial == 1)
    }

    /// M7 step 2: after the first page, every branch's tracking and HEAD's unpushed and unpulled commits; change sizes
    /// for the rows that came into view and stayed, read together.
    @Test func rowsKnowTheirStateAndSize() async throws {
        let id: @Sendable (Int) -> String = { String(format: "%040x", $0) }
        let runner = FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains("--show-toplevel") {
                return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
            }
            if arguments.contains("symbolic-ref") {
                return arguments.last == "HEAD" ? .exited(0, stdout: "main\n") : .exited(1)
            }
            if arguments.contains("--verify") {
                return arguments.last == "HEAD" ? .exited(0, stdout: id(2) + "\n") : .exited(1)
            }
            if arguments.contains("for-each-ref") {
                return .exited(0, stdout: "refs/heads/main\0origin/main\0ahead 1, behind 1\nrefs/heads/topic\0\0\n")
            }
            if arguments.contains("--left-right") {
                return .exited(0, stdout: "<\(id(2))\n>\(id(1))\n")
            }
            if arguments.contains("--numstat") {
                let ids = arguments.filter { $0.count == 40 }
                return .exited(0, stdout: ids.map { "\u{1E}\($0)\0\n3\t1\ta.txt\0" }.joined())
            }
            if arguments.contains("log") {
                let commits = [(1, 3, "origin/main"), (2, 3, "main"), (3, 0, "")].map { index, parent, ref in
                    [id(index), parent > 0 ? id(parent) : "", "Ada", "ada@example.com", "1700000000", ref.isEmpty ? "" : "refs/heads/\(ref)", "commit \(index)"].joined(separator: "\0")
                }
                return .exited(0, stdout: commits.map { $0 + "\0" }.joined())
            }
            return .exited(0)
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.appeared()

        #expect(store.tracking == ["main": .tracking(upstream: "origin/main", ahead: 1, behind: 1), "topic": .noUpstream])
        #expect(store.headTracking == .tracking(upstream: "origin/main", ahead: 1, behind: 1))
        #expect(store.mark(of: id(2)) == .unpushed(upstream: "origin/main"))
        #expect(store.mark(of: id(1)) == .unpulled(upstream: "origin/main"))
        #expect(store.mark(of: id(3)) == nil)

        store.rowAppeared(id(1))
        store.rowAppeared(id(3))
        store.rowAppeared(id(1))
        store.rowDisappeared(id(3))
        for _ in 0..<100 where store.changeSizes.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(store.changeSizes == [id(1): ChangeSize(added: 3, deleted: 1, files: 1)])
        let reads = runner.commands.filter { $0.arguments.contains("--numstat") }
        #expect(reads.count == 1)
        #expect(reads.first?.arguments.contains(id(3)) == false)
    }

    /// M7 step 3: a focus walks its branch only; a jump to a commit outside it brings every branch back; a focused
    /// branch that's gone falls back to every branch.
    @Test func aFocusWalksItsBranchAndAJumpOutsideWidensIt() async throws {
        let id: @Sendable (String) -> String = { name in String(repeating: name, count: 20) }
        let runner = FakeCommandRunner { command in
            let arguments = command.arguments
            let onTopic = arguments.contains("refs/heads/topic")
            if arguments.contains("--show-toplevel") {
                return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
            }
            if arguments.contains("symbolic-ref") {
                return arguments.last == "HEAD" ? .exited(0, stdout: "main\n") : .exited(1)
            }
            if arguments.contains("--verify"), let revision = arguments.last {
                switch revision {
                case "HEAD": return .exited(0, stdout: id("a1") + "\n")
                case "refs/heads/topic": return .exited(0, stdout: id("b2") + "\n")
                case "\(id("a1"))^{commit}": return .exited(0, stdout: id("a1") + "\n")
                default: return .exited(1)
                }
            }
            if arguments.contains("for-each-ref") {
                return .exited(0, stdout: "refs/heads/topic\0\0\n")
            }
            if arguments.contains("--topo-order"), arguments.contains("rev-list") {
                return .exited(0, stdout: (onTopic ? ["b2", "c3"] : ["a1", "b2", "c3"]).map { id($0) + "\n" }.joined())
            }
            if arguments.contains("log") {
                let all = [("a1", "c3", "refs/heads/main"), ("b2", "c3", "refs/heads/topic"), ("c3", "", "")]
                let commits = all.filter { !onTopic || $0.0 != "a1" }.map { name, parent, ref in
                    [id(name), parent.isEmpty ? "" : id(parent), "Ada", "ada@example.com", "1700000000", ref, name].joined(separator: "\0")
                }
                return .exited(0, stdout: commits.map { $0 + "\0" }.joined())
            }
            return .exited(0)
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.appeared()
        let topic = Ref(kind: .branch, name: "topic")

        await store.focus(.branch(topic))
        #expect(store.scope == .branch(topic))
        #expect(store.rows.map(\.commit.subject) == ["b2", "c3"])
        #expect(runner.commands.last { $0.arguments.contains("log") }?.arguments.suffix(2) == ["refs/heads/topic", "--"])

        await store.jump(to: .revision(id("a1")))
        #expect(store.scope == .all)
        #expect(store.jump?.commitID == id("a1"))
        #expect(store.rows.map(\.commit.subject) == ["a1", "b2", "c3"])

        await store.focus(.branch(Ref(kind: .branch, name: "gone")))
        #expect(store.scope == .all)
        #expect(store.rows.count == 3)
    }

    /// A repository at `/work/hello` cloned from github.com/octo/hello, on `head`, whose first page has these refs.
    /// `pushedByAuthor`: what `newestCommit(byEmail:onRemote:in:)` finds on origin (BF-20).
    static func gitHubRepository(head: String, branches: String, refs: [String], pushedByAuthor: String? = nil) -> FakeCommandRunner {
        FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains(where: { $0.hasPrefix("--author=") }) {
                #expect(arguments.contains("--author=<ada@example.com>") && arguments.contains("--remotes=origin"))
                return .exited(0, stdout: pushedByAuthor.map { $0 + "\n" } ?? "")
            }
            if arguments.contains("--show-toplevel") {
                return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
            }
            if arguments.contains("symbolic-ref") {
                return .exited(0, stdout: "\(head)\n")
            }
            if arguments.contains("--verify") {
                return .exited(0, stdout: String(repeating: "a", count: 40) + "\n")
            }
            if arguments.contains(#"^remote\..+\.url$"#) {
                return .exited(0, stdout: "remote.origin.url\nhttps://github.com/octo/hello.git\0")
            }
            if arguments.contains("for-each-ref") {
                return .exited(0, stdout: branches)
            }
            if arguments.contains("log") {
                let commits = refs.enumerated().map { index, refs in
                    [String(repeating: "\(index + 1)", count: 40), "", "Ada", "ada@example.com", "1700000000", refs, "commit \(index)"].joined(separator: "\0")
                }
                return .exited(0, stdout: commits.joined(separator: "\0") + "\0")
            }
            return .exited(0)
        }
    }

    /// CR-13: the checked-out branch's pull request is looked up under its upstream's name; the graph's pills get theirs,
    /// Create for a pushed branch without one, and nothing for the default branch.
    @Test func theHeadBranchAndTheGraphsPillsGetTheirPullRequests() async throws {
        let runner = Self.gitHubRepository(
            head: "work",
            branches: "refs/heads/work\0*\0refs/remotes/origin/feature\nrefs/heads/main\0 \0refs/remotes/origin/main\n" +
                "refs/remotes/origin/feature\0 \0\nrefs/remotes/origin/topic\0 \0\nrefs/remotes/origin/main\0 \0\n",
            refs: ["HEAD -> refs/heads/work, refs/remotes/origin/feature, refs/remotes/origin/topic, refs/remotes/upstream/topic",
                   "refs/heads/main, refs/remotes/origin/main"]
        )
        let pullRequest = BranchPullRequest(number: 8, title: "Graph", url: URL(string: "https://github.com/octo/hello/pull/8")!, state: .open)
        let asked = Mutex<[String]>([])
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner), lookUpBranchPullRequests: { gitHub, names in
            asked.withLock { $0 = names }
            #expect(gitHub == GitHubRepository(host: "github.com", owner: "octo", name: "hello"))
            return BranchPullRequests(defaultBranch: "main", branches: [
                "feature": .init(isOnGitHub: true, pullRequest: pullRequest), "topic": .init(isOnGitHub: true), "main": .init(isOnGitHub: true),
            ])
        })

        await store.load()

        #expect(Set(asked.withLock { $0 }) == ["feature", "topic", "main"])
        #expect(store.headPullRequest == .pullRequest(pullRequest))
        #expect(store.refPullRequests[Ref(kind: .branch, name: "work", isHead: true)] == .pullRequest(pullRequest))
        #expect(store.refPullRequests[Ref(kind: .remoteBranch, name: "origin/topic")] == .create(URL(string: "https://github.com/octo/hello/compare/main...topic?expand=1")!))
        // Another remote's branch belongs to another repository; the default branch never gets an item.
        #expect(store.refPullRequests[Ref(kind: .remoteBranch, name: "upstream/topic")] == nil)
        #expect(store.refPullRequests[Ref(kind: .branch, name: "main")] == nil)
        #expect(store.refPullRequests[Ref(kind: .remoteBranch, name: "origin/main")] == nil)
    }

    /// CR-13: a branch that was never pushed says so; on the default branch there's no chip.
    @Test(arguments: [("spike", BranchPullRequestStatus.notOnGitHub), ("main", nil)])
    func anUnpushedBranchSaysSoAndTheDefaultBranchShowsNothing(head: String, expected: BranchPullRequestStatus?) async throws {
        let runner = Self.gitHubRepository(head: head, branches: "refs/heads/\(head)\0*\0\n", refs: ["HEAD -> refs/heads/\(head)"])
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner), lookUpBranchPullRequests: { _, names in
            BranchPullRequests(defaultBranch: "main", branches: Dictionary(uniqueKeysWithValues: names.map { ($0, .init(isOnGitHub: $0 == "main")) }))
        })

        await store.load()

        #expect(store.headPullRequest == expected)
    }

    /// M7 step 4: with uncommitted changes, a "Working changes" row sits above HEAD's commit, in ↑ and ↓ order too, and
    /// goes once they're committed. An edit reloads their detail only when it touches what the status lists; while the
    /// view is hidden, nothing is read until it's shown.
    @Test func theWorkingChangesSitAboveHead() async throws {
        let id: @Sendable (Int) -> String = { String(format: "%040x", $0) }
        let status = Mutex("1 .M N... 100644 100644 100644 aaa aaa notes.txt\0? draft.md\0")
        let runner = FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains("--show-toplevel") {
                return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
            }
            if arguments.contains("symbolic-ref") {
                return arguments.last == "HEAD" ? .exited(0, stdout: "main\n") : .exited(1)
            }
            if arguments.contains("--verify") {
                return arguments.last == "HEAD" ? .exited(0, stdout: id(2) + "\n") : .exited(1)
            }
            if arguments.contains("status") {
                return .exited(0, stdout: status.withLock { $0 })
            }
            if arguments.contains("log") {
                let commits = [(1, 2, "refs/remotes/origin/main"), (2, 3, "HEAD -> refs/heads/main"), (3, 0, "")].map { index, parent, refs in
                    [id(index), parent > 0 ? id(parent) : "", "Ada", "ada@example.com", "1700000000", refs, "commit \(index)"].joined(separator: "\0")
                }
                return .exited(0, stdout: commits.map { $0 + "\0" }.joined())
            }
            return .exited(0)
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.appeared()

        let working = try #require(store.working)
        #expect(working.headID == id(2))
        #expect(working.status == WorkingStatus(unstaged: 1, untracked: 1, paths: ["notes.txt", "draft.md"], untrackedPaths: ["draft.md"], unstagedPaths: ["notes.txt"]))
        // origin/main's line comes down into HEAD, so the working changes take the next column.
        #expect(working.graph == GraphRow(lane: 1, outgoing: [1], passing: [0]))
        #expect(store.neighbour(of: id(1), by: 1) == WorkingRow.id)
        #expect(store.neighbour(of: WorkingRow.id, by: 1) == id(2))
        #expect(store.neighbour(of: id(2), by: -1) == WorkingRow.id)
        #expect(store.neighbour(of: WorkingRow.id, by: -1) == id(1))
        #expect(store.neighbour(of: id(3), by: 1) == id(3))

        let revision = store.workingRevision
        await store.workingTreeEdited(WorkingTreeEdits(paths: [".build/out.o"]))
        #expect(store.workingRevision == revision)
        await store.workingTreeEdited(WorkingTreeEdits(paths: ["notes.txt"]))
        #expect(store.workingRevision == revision + 1)

        store.disappeared()
        status.withLock { $0 = "" }
        let reads = runner.commands.count { $0.arguments.contains("status") }
        await store.workingTreeEdited(WorkingTreeEdits(touchesIndex: true))
        #expect(runner.commands.count { $0.arguments.contains("status") } == reads)
        #expect(store.working != nil)

        await store.appeared()

        #expect(store.working == nil)
        #expect(store.workingRevision == revision + 2)
        #expect(store.neighbour(of: id(1), by: 1) == id(2))
    }

    /// BF-22: after a commit moves HEAD and the graph reloads, the working changes' row goes on following the working
    /// tree, whose edits are reported as before.
    @Test func theWorkingRowFollowsEditsAfterACommitMovesHead() async throws {
        let id: @Sendable (Int) -> String = { String(format: "%040x", $0) }
        let status = Mutex("1 .M N... 100644 100644 100644 aaa aaa notes.txt\0? draft.md\0? probe.md\0")
        let head = Mutex(2)
        let runner = FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains("--show-toplevel") {
                return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
            }
            if arguments.contains("symbolic-ref") {
                return arguments.last == "HEAD" ? .exited(0, stdout: "main\n") : .exited(1)
            }
            if arguments.contains("--verify") {
                return arguments.last == "HEAD" ? .exited(0, stdout: id(head.withLock { $0 }) + "\n") : .exited(1)
            }
            if arguments.contains("status") {
                return .exited(0, stdout: status.withLock { $0 })
            }
            if arguments.contains("log") {
                let tip = head.withLock { $0 }
                // HEAD's commit is `tip`; a commit made on top of it has the next number.
                let commits = (tip == 2 ? [(2, 3, "HEAD -> refs/heads/main"), (3, 0, "")] : [(4, 2, "HEAD -> refs/heads/main"), (2, 3, ""), (3, 0, "")]).map { index, parent, refs in
                    [id(index), parent > 0 ? id(parent) : "", "Ada", "ada@example.com", "1700000000", refs, "commit \(index)"].joined(separator: "\0")
                }
                return .exited(0, stdout: commits.map { $0 + "\0" }.joined())
            }
            return .exited(0)
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.appeared()
        #expect(store.working?.status.untracked == 2)
        #expect(store.working?.headID == id(2))

        // A commit: HEAD moves on, and the changes it took are gone from the status.
        head.withLock { $0 = 4 }
        status.withLock { $0 = "? probe.md\0" }
        await store.gitChanged()
        #expect(store.working?.headID == id(4))
        #expect(store.working?.status.untracked == 1)
        #expect(store.working?.status.unstaged == 0)

        // Then the probe file goes.
        status.withLock { $0 = "? a.md\0? b.md\0" }
        await store.workingTreeEdited(WorkingTreeEdits(touchesIndex: true))
        #expect(store.working?.status.untracked == 2)
        #expect(store.working?.headID == id(4))
    }

    /// M7 step 5: numbers named in messages are looked up together, one query per repository, each once; one that failed
    /// is asked again. The parser has the repository's remote, the user's patterns and the repository's own.
    @Test func referencesAreLookedUpTogetherOncePerRepository() async throws {
        let merged = ReferenceSummary(kind: .pullRequest, number: 12, title: "feat: graph", url: URL(string: "https://github.com/octo/hello/pull/12")!, state: .merged)
        let asked = Mutex<[String]>([])
        let isFailing = Mutex(true)
        let runner = Self.gitHubRepository(head: "main", branches: "refs/heads/main\0*\0\n", refs: ["HEAD -> refs/heads/main", "", ""])
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner), lookUpReferences: { gitHub, numbers in
            asked.withLock { $0.append("\(gitHub.owner)/\(gitHub.name) \(numbers.sorted())") }
            if gitHub.name == "other", isFailing.withLock({ $0 }) {
                throw URLError(.timedOut)
            }
            return numbers.contains(12) ? [12: merged] : [:]
        }, lookUpAutolinks: { _ in [RepositoryAutolink(keyPrefix: "T-", urlTemplate: "https://t.example/<num>", isAlphanumeric: nil)] })
        store.userAutolinks = [CustomAutolink(prefix: "ABC-", urlTemplate: "https://tracker.example.com/ABC-<num>")]
        await store.load()
        let settled = {
            for _ in 0..<100 where store.references.values.contains(.loading) {
                try await Task.sleep(for: .milliseconds(10))
            }
        }

        #expect(store.autolinker.repository == GitHubRepository(host: "github.com", owner: "octo", name: "hello"))
        #expect(store.autolinker.customAutolinks.map(\.prefix) == ["ABC-", "T-"])

        let own12 = IssueReference(owner: "octo", name: "hello", number: 12)
        let own13 = IssueReference(owner: "octo", name: "hello", number: 13)
        let other = IssueReference(owner: "octo", name: "other", number: 3)
        store.lookUp([own12, other])
        store.lookUp([own13, own12])
        try await settled()

        #expect(store.references[own12] == .found(merged))
        #expect(store.references[own13] == .missing)
        #expect(store.references[other] == .failed(URLError(.timedOut).localizedDescription))
        #expect(asked.withLock { $0 }.sorted() == ["octo/hello [12, 13]", "octo/other [3]"])

        isFailing.withLock { $0 = false }
        store.lookUp([own12, own13, other])
        try await settled()

        #expect(store.references[other] == .missing)
        #expect(asked.withLock { $0 }.count == 3)
    }

    /// CR-17: a commit author's picture is asked once per email. A commit GitHub doesn't have isn't remembered, and
    /// nothing is asked before the repository's GitHub remote is known.
    @Test func authorPicturesAreLookedUpOncePerEmail() async throws {
        let runner = Self.gitHubRepository(head: "main", branches: "refs/heads/main\0*\0\n", refs: ["HEAD -> refs/heads/main", "", ""])
        let picture = try #require(URL(string: "https://avatars.githubusercontent.com/u/1?s=64"))
        let asked = Mutex<[String]>([])
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner), lookUpCommitAuthor: { gitHub, id in
            asked.withLock { $0.append(id) }
            #expect(gitHub == GitHubRepository(host: "github.com", owner: "octo", name: "hello"))
            return id.hasPrefix("1") ? .unknownCommit : .user(avatarURL: picture)
        })
        let early = Commit(id: String(repeating: "9", count: 40), parents: [], authorName: "Ada", authorEmail: "ada@example.com", authorDate: .now, refs: [], subject: "x")
        #expect(await store.authorAvatar(of: early) == nil)

        await store.load()
        let commits = store.rows.map(\.commit)
        #expect(await store.authorAvatar(of: commits[0]) == nil)
        let commitStore = store.commitStore(for: commits[1])
        await commitStore.load()
        #expect(commitStore.authorAvatarURL == picture)
        #expect(await store.authorAvatar(of: commits[2]) == picture)
        #expect(asked.withLock { $0 } == [commits[0].id, commits[1].id])
    }

    /// BF-20: GitHub doesn't have an unpushed commit, so the author's newest commit on origin answers, once per email.
    @Test func anUnpushedCommitGetsItsAuthorsPictureFromAPushedOne() async throws {
        let pushed = String(repeating: "b", count: 40)
        let runner = Self.gitHubRepository(head: "main", branches: "refs/heads/main\0*\0\n", refs: ["HEAD -> refs/heads/main", ""], pushedByAuthor: pushed)
        let picture = try #require(URL(string: "https://avatars.githubusercontent.com/u/1?s=64"))
        let asked = Mutex<[String]>([])
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner), lookUpCommitAuthor: { _, id in
            asked.withLock { $0.append(id) }
            return id == pushed ? .user(avatarURL: picture) : .unknownCommit
        })
        await store.load()
        let commits = store.rows.map(\.commit)

        #expect(await store.authorAvatar(of: commits[0]) == picture)
        #expect(await store.authorAvatar(of: commits[1]) == picture)
        #expect(asked.withLock { $0 } == [commits[0].id, pushed])
    }
}

/// Opt-in, read-only: `AGUI_LIVE=1 AGUI_GIT_GIT=<a clone of git/git> swift test -c release -Xswiftc -enable-testing
/// --package-path Packages/AnotherGitUIKit --filter GraphJumpLiveTests`. Opens git/git's graph through the store, then jumps
/// 20,000 commits down it (M7 step 1). Measured 2026-12-03 with a commit-graph: 0.65–0.72 s optimized, about 2 s in a
/// Debug build, so the bar of 1 s holds for optimized builds only.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE"] == "1" && ProcessInfo.processInfo.environment["AGUI_GIT_GIT"] != nil))
struct GraphJumpLiveTests {
    @Test func aJumpTwentyThousandCommitsDown() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["AGUI_GIT_GIT"])
        let store = RepositoryStore(repository: Repository(path: path), git: Git(runner: SubprocessRunner()))
        let opened = ContinuousClock.now
        await store.appeared()
        let openTime = ContinuousClock.now - opened
        let head = try #require(store.jump)
        let headDepth = try #require(store.rows.firstIndex { $0.id == head.commitID })
        // The commit 20,000 down the walk, in the graph's order.
        let walk = try await SubprocessRunner().run(Command(Git.defaultPath, ["-C", path, "rev-list", "--topo-order", "-n", "20001", "--branches", "--remotes", "--"]))
        let target = try #require(walk.stdoutText.split(separator: "\n").last.map(String.init))

        let started = ContinuousClock.now
        await store.jump(to: .revision(target))
        let jumpTime = ContinuousClock.now - started

        print("live: git/git opened in \(openTime) at HEAD \(headDepth) deep; a jump 20,000 deep took \(jumpTime): rows=\(store.rows.count) columns=\(store.graphColumns)")
        #expect(store.jump?.commitID == target)
        #expect(store.rows.firstIndex { $0.id == target } == 20_000)
        #if !DEBUG
        #expect(jumpTime < .seconds(1))
        #endif
    }
}
