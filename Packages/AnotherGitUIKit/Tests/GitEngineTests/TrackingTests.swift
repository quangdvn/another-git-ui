import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct TrackingTests {
    let git = Git(runner: SubprocessRunner())

    /// `main` is "one", "two"; `origin/main` is "one" plus "remote". Local branches: `ahead` (two commits on
    /// origin/main), `behind` (at "one", tracking origin/main), `main` (diverged: one each way), `local` (no upstream)
    /// and `orphaned` (its upstream pruned).
    func repository() throws -> Fixture {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        try repo.git("switch", "-q", "-c", "remote-work")
        try repo.commit("remote", date: 1_700_000_100)
        try repo.git("update-ref", "refs/remotes/origin/main", "HEAD")
        try repo.git("update-ref", "refs/remotes/origin/old", "HEAD")
        try repo.git("switch", "-q", "main")
        try repo.git("branch", "-q", "-D", "remote-work")
        try repo.commit("two", date: 1_700_000_200)
        try repo.git("remote", "add", "origin", "https://example.com/octo/hello.git")
        for (branch, start) in [("main", nil), ("ahead", "origin/main"), ("behind", "main~1"), ("orphaned", "main")] as [(String, String?)] {
            if let start {
                try repo.git("branch", "-q", branch, start)
            }
            try repo.git("config", "branch.\(branch).remote", "origin")
            try repo.git("config", "branch.\(branch).merge", branch == "orphaned" ? "refs/heads/old" : "refs/heads/main")
        }
        try repo.git("switch", "-q", "ahead")
        try repo.commit("ahead one", date: 1_700_000_300)
        try repo.commit("ahead two", date: 1_700_000_400)
        try repo.git("switch", "-q", "main")
        try repo.git("branch", "-q", "local")
        try repo.git("update-ref", "-d", "refs/remotes/origin/old")
        return repo
    }

    @Test func everyBranchSaysHowFarItIsFromItsUpstream() async throws {
        let repo = try repository()
        let repository = try await git.inspect(repo.root).repository

        let tracking = try await git.branchTracking(in: repository)

        #expect(tracking == [
            "main": .tracking(upstream: "origin/main", ahead: 1, behind: 1),
            "ahead": .tracking(upstream: "origin/main", ahead: 2, behind: 0),
            "behind": .tracking(upstream: "origin/main", ahead: 0, behind: 1),
            "local": .noUpstream,
            "orphaned": .gone(upstream: "origin/old"),
        ])
    }

    /// Only HEAD's branch is marked: its commit "two" isn't pushed, and origin/main's "remote" isn't pulled.
    @Test func headsUnpushedAndUnpulledCommits() async throws {
        let repo = try repository()
        let repository = try await git.inspect(repo.root).repository
        let divergence = try #require(try await git.headDivergence(in: repository))

        #expect(divergence.unpushed == [try repo.git("rev-parse", "main")])
        #expect(divergence.unpulled == [try repo.git("rev-parse", "origin/main")])

        try repo.git("switch", "-q", "local")
        #expect(try await git.headDivergence(in: repository) == nil)
        try repo.git("switch", "-q", "--detach")
        #expect(try await git.headDivergence(in: repository) == nil)
    }

    /// A rename with one more line, a binary file, a new file with a space, and a merge against its first parent.
    @Test func changeSizesCountLinesAndFiles() async throws {
        let repo = try Fixture()
        try repo.write(Data("one\ntwo\nthree\n".utf8), to: "a.txt")
        try repo.write(Data([0, 1, 2]), to: "bin.dat")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "root", date: 1_700_000_000)
        try repo.git("mv", "a.txt", "renamed.txt")
        try repo.write(Data("one\ntwo\nthree\nfour\n".utf8), to: "renamed.txt")
        try repo.write(Data([0, 9, 2, 3]), to: "bin.dat")
        try repo.write(Data("new\n".utf8), to: "sp ace.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "change", date: 1_700_000_100)
        try repo.git("switch", "-q", "-c", "side", "HEAD~1")
        try repo.commit("side", date: 1_700_000_200)
        try repo.git("switch", "-q", "main")
        try repo.git("merge", "-q", "--no-edit", "side", date: 1_700_000_300)
        let repository = try await git.inspect(repo.root).repository
        let ids = try repo.git("rev-list", "--topo-order", "main").split(separator: "\n").map(String.init)

        let sizes = try await git.changeSizes(of: ids + ["--all", ""], in: repository)

        let (merge, side, change, root) = (ids[0], try repo.git("rev-parse", "side"), try repo.git("rev-parse", "main~1"), try repo.git("rev-parse", "main~2"))
        #expect(sizes.count == 4)
        #expect(sizes[merge] == ChangeSize(added: 1, deleted: 0, files: 1))
        #expect(sizes[side] == ChangeSize(added: 1, deleted: 0, files: 1))
        #expect(sizes[change] == ChangeSize(added: 2, deleted: 0, files: 3))
        #expect(sizes[root] == ChangeSize(added: 3, deleted: 0, files: 2))
    }

    @Test(arguments: [
        ("refs/heads/a\0origin/a\0", BranchTracking.tracking(upstream: "origin/a", ahead: 0, behind: 0)),
        ("refs/heads/a\0origin/a\0ahead 12", .tracking(upstream: "origin/a", ahead: 12, behind: 0)),
        ("refs/heads/a\0origin/a\0ahead 3, behind 40", .tracking(upstream: "origin/a", ahead: 3, behind: 40)),
        ("refs/heads/a\0origin/a\0gone", .gone(upstream: "origin/a")),
        ("refs/heads/a\0\0", .noUpstream),
    ])
    func trackingParses(line: String, tracking: BranchTracking) {
        #expect(Git.parseTracking(line + "\n") == ["a": tracking])
    }
}
