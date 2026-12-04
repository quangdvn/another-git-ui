import Foundation
import GitEngine
import GitHubAPI
import Shell
import Synchronization
import Testing
@testable import AppState

/// Names a fake command or lookup was given.
final class RecordedNames: Sendable {
    let names = Mutex<[String]>([])

    var value: [String] {
        names.withLock { $0 }
    }
}

@MainActor
@Suite struct BranchCleanupTests {
    nonisolated static func id(_ digit: Character) -> String { String(repeating: digit, count: 40) }
    nonisolated static let missing = id("f")

    /// Local branches: `wip` is HEAD's, `elsewhere` is checked out in another worktree, and `my-fix` tracks
    /// `origin/fix/thing`. From the second read on, `older` has moved and `done` is checked out in a worktree; from the
    /// third, `my-fix` is gone, as git deleted it while refusing `rebasing`.
    nonisolated static func branchInfos(read: Int) -> String {
        var lines = [
            "refs/heads/wip\0*\0origin/wip\0gone\0/work/hello\0\(id("1"))\01700000900\0Ada\0WIP",
            "refs/heads/main\0 \0origin/main\0\0\0\(id("0"))\01700000800\0Ada\0Main",
            "refs/heads/done\0 \0origin/done\0gone\0\(read == 1 ? "" : "/work/hello-done")\0\(id("2"))\01700000700\0Ada\0Done",
            "refs/heads/older\0 \0origin/older\0gone\0\0\(read == 1 ? id("3") : id("e"))\01700000600\0Ada\0Older",
            "refs/heads/ahead\0 \0origin/ahead\0gone\0\0\(id("4"))\01700000500\0Ada\0Ahead",
            "refs/heads/gone-commit\0 \0origin/gone-commit\0gone\0\0\(id("5"))\01700000400\0Ada\0Closed",
            "refs/heads/elsewhere\0 \0origin/elsewhere\0gone\0/work/hello-review\0\(id("6"))\01700000300\0Ada\0Review",
            "refs/heads/open\0 \0origin/open\0\0\0\(id("7"))\01700000200\0Ada\0Open",
            "refs/heads/rebasing\0 \0origin/rebasing\0gone\0\0\(id("9"))\01700000140\0Ada\0Rebasing",
            "refs/heads/develop\0 \0origin/develop\0\0\0\(id("a"))\01700000130\0Ada\0Develop",
            "refs/heads/local\0 \0\0\0\0\(id("b"))\01700000100\0Ada\0Local",
            "refs/remotes/origin/main\0 \0\0\0\0\(id("0"))\01700000800\0Ada\0Main",
        ]
        if read < 3 {
            lines.insert("refs/heads/my-fix\0 \0origin/fix/thing\0gone\0\0\(id("8"))\01700000150\0Ada\0Fix", at: 8)
        }
        return lines.map { $0 + "\n" }.joined()
    }

    nonisolated static func pullRequest(_ number: Int, _ state: BranchPullRequest.State, head: String?) -> BranchPullRequest {
        BranchPullRequest(number: number, title: "PR \(number)", url: URL(string: "https://github.com/octo/hello/pull/\(number)")!, state: state, base: "main", head: head)
    }

    /// Answers the reads above, `rev-parse --verify` (the missing commit isn't there), `merge-base --is-ancestor`
    /// (`ahead` isn't behind its pull request) and `branch -D`, which refuses `rebasing`.
    static func runner(deleted: RecordedNames) -> FakeCommandRunner {
        let reads = Mutex(0)
        return FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains(where: { $0.contains("%(authorname)") }) {
                return .exited(0, stdout: Self.branchInfos(read: reads.withLock { reads in
                    reads += 1
                    return reads
                }))
            }
            if arguments.contains("--verify") {
                let target = arguments.last ?? ""
                return target.hasPrefix(Self.missing) ? .exited(1) : .exited(0, stdout: String(target.prefix(40)) + "\n")
            }
            if arguments.contains("--is-ancestor") {
                return .exited(arguments.contains(Self.id("4")) ? 1 : 0)
            }
            if arguments.contains("-D") {
                let names = Array(arguments.drop { $0 != "-D" }.dropFirst())
                deleted.names.withLock { $0 = names }
                return names.contains("rebasing") ? .exited(1, stderr: "error: cannot delete branch 'rebasing' used by worktree at '/work/hello-rebase'") : .exited(0)
            }
            return .exited(0)
        }
    }

    static func store(runner: FakeCommandRunner, asked: RecordedNames) -> BranchCleanupStore {
        BranchCleanupStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner),
                           gitHub: GitHubRepository(host: "github.com", owner: "octo", name: "hello"), lookUp: { _, names in
            asked.names.withLock { $0 = names }
            let finished: [String: BranchPullRequest] = [
                "wip": Self.pullRequest(1, .merged, head: Self.id("1")),
                "main": Self.pullRequest(2, .merged, head: Self.id("0")),
                "done": Self.pullRequest(3, .merged, head: Self.id("2")),
                "older": Self.pullRequest(4, .merged, head: Self.id("c")),
                "ahead": Self.pullRequest(5, .merged, head: Self.id("d")),
                "gone-commit": Self.pullRequest(6, .closed, head: Self.missing),
                "elsewhere": Self.pullRequest(7, .merged, head: Self.id("6")),
                "open": Self.pullRequest(8, .open, head: Self.id("7")),
                "fix/thing": Self.pullRequest(9, .merged, head: Self.id("8")),
                "rebasing": Self.pullRequest(10, .merged, head: Self.id("9")),
                "develop": Self.pullRequest(11, .merged, head: Self.id("a")),
            ]
            return BranchPullRequests(defaultBranch: "main", branches: finished.mapValues { pullRequest in
                .init(isOnGitHub: pullRequest.number == 11, pullRequest: pullRequest)
            })
        }, gitHubName: { $0 == "my-fix" ? "fix/thing" : $0 })
    }

    /// M8 step 4: a branch is offered only when its pull request was merged or closed and none is open, it isn't
    /// checked out, and its tip is the pull request's last commit or behind it. One GitHub still has, as a long-lived
    /// `develop` after a release, starts unticked (review), and the command follows the ticks.
    @Test func onlyFinishedUncheckedOutBranchesTheirPullRequestCoversAreOffered() async throws {
        let asked = RecordedNames()
        let store = Self.store(runner: Self.runner(deleted: RecordedNames()), asked: asked)

        await store.load()

        #expect(asked.value == ["ahead", "develop", "done", "elsewhere", "fix/thing", "gone-commit", "local", "main", "older", "open", "rebasing", "wip"])
        guard case .ready(let branches) = store.state else {
            Issue.record("Expected a list, got \(store.state)")
            return
        }
        #expect(branches.map(\.name) == ["wip", "done", "older", "ahead", "gone-commit", "elsewhere", "my-fix", "rebasing", "develop"])
        #expect(branches.map(\.verdict) == [.current, .deletable, .deletable, .hasNewerCommits, .unknownLastCommit, .checkedOut("/work/hello-review"),
                                            .deletable, .deletable, .deletable])
        #expect(store.deleteCommand == "git branch -D done older my-fix rebasing")
        store.chosen.remove("older")
        store.chosen.insert("develop")
        #expect(store.deleteCommand == "git branch -D done my-fix rebasing develop")
    }

    /// M8 step 4: Delete reads the branches again and leaves one that moved or was checked out since. Git deletes the
    /// rest even when it refuses one, so the branches it did delete still get their restore commands (review).
    @Test func deleteLeavesChangedBranchesAndReportsWhatAPartialRefusalDeleted() async throws {
        let deleted = RecordedNames()
        let store = Self.store(runner: Self.runner(deleted: deleted), asked: RecordedNames())
        await store.load()

        await store.delete()

        #expect(deleted.value == ["my-fix", "rebasing"])
        #expect(store.state == .done(deleted: [DeletedBranch(name: "my-fix", commit: Self.id("8"))], left: ["done", "older", "rebasing"],
                                     problem: "git branch failed: error: cannot delete branch 'rebasing' used by worktree at '/work/hello-rebase'"))
        #expect(DeletedBranch(name: "my-fix", commit: Self.id("8")).restoreCommand == "git branch my-fix \(Self.id("8"))")
    }

    /// M8 review: with no gh account for the host, the lookup has no client and says so, rather than spinning.
    @Test func noAccountForTheHostSaysSo() async throws {
        let store = BranchCleanupStore(repository: Repository(path: "/work/hello"), git: Git(runner: Self.runner(deleted: RecordedNames())),
                                       gitHub: GitHubRepository(host: "github.com", owner: "octo", name: "hello"),
                                       lookUp: { _, _ in throw CancellationError() }, gitHubName: { $0 })

        await store.load()

        #expect(store.state == .failed("No gh account is signed in to this repository's host. Sign in with gh, then check again in Setup."))
    }
}
