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

    /// A repository at `/work/hello` cloned from github.com/octo/hello, on `head`, whose first page has these refs.
    static func gitHubRepository(head: String, branches: String, refs: [String]) -> FakeCommandRunner {
        FakeCommandRunner { command in
            let arguments = command.arguments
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
}
