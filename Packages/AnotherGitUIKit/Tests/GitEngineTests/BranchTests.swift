import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct BranchTests {
    let git = Git(runner: SubprocessRunner())

    /// An origin with main, feature, topic and fix, newest last, and a clone of it with only main checked out.
    func clone() throws -> (origin: Fixture, clone: URL) {
        let origin = try Fixture("origin")
        try origin.commit("base", date: 1_700_000_000)
        try origin.git("branch", "feature")
        try origin.git("switch", "-q", "-c", "topic")
        try origin.commit("topic work", date: 1_700_000_200)
        try origin.git("switch", "-q", "-c", "fix", "main")
        try origin.commit("fix work", date: 1_700_000_300)
        try origin.git("switch", "-q", "main")
        let clone = origin.root.deletingLastPathComponent().appending(path: "clone")
        try origin.git("clone", "-q", origin.root.path, clone.path)
        return (origin, clone)
    }

    /// CR-09: local branches newest first with the current one marked, and only the remote branches that no local branch
    /// tracks or is named after.
    @Test func branchesComeNewestFirstAndRemoteOnesOnlyWithoutALocalBranch() async throws {
        let (origin, clone) = try clone()
        // Named like origin/topic but not tracking it: switching to origin/topic would collide with it.
        try origin.git("-C", clone.path, "branch", "--no-track", "topic", "origin/topic")
        let repository = try await git.inspect(clone).repository

        let branches = try await git.branches(in: repository)

        #expect(branches.local == [Ref(kind: .branch, name: "topic"), Ref(kind: .branch, name: "main", isHead: true)])
        #expect(branches.remote == [Ref(kind: .remoteBranch, name: "origin/fix"), Ref(kind: .remoteBranch, name: "origin/feature")])
    }

    /// CR-09: a remote branch gets a local branch that tracks it, and a local branch is checked out as it is.
    @Test func aSwitchMovesHeadAndARemoteBranchGetsALocalBranchThatTracksIt() async throws {
        let (origin, clone) = try clone()
        let repository = try await git.inspect(clone).repository

        try await git.switchBranch(to: Ref(kind: .remoteBranch, name: "origin/fix"), in: repository)
        #expect(try await git.inspect(clone).head == .branch("fix"))
        #expect(try origin.git("-C", clone.path, "rev-parse", "--abbrev-ref", "fix@{upstream}") == "origin/fix")
        #expect(try await git.branches(in: repository).remote.map(\.name) == ["origin/topic", "origin/feature"])

        try await git.switchBranch(to: Ref(kind: .branch, name: "main"), in: repository)
        #expect(try await git.inspect(clone).head == .branch("main"))
    }

    /// CR-09: changed tracked files block a switch, staged or not; untracked files don't.
    @Test func onlyTrackedChangesCount() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        let repository = try await git.inspect(repo.root).repository
        #expect(try await !git.hasTrackedChanges(in: repository))

        try repo.write(Data("new\n".utf8), to: "untracked notes.txt")
        #expect(try await !git.hasTrackedChanges(in: repository))

        try repo.write(Data("changed\n".utf8), to: "base.txt")
        #expect(try await git.hasTrackedChanges(in: repository))
        try repo.git("add", "base.txt")
        #expect(try await git.hasTrackedChanges(in: repository))
    }

    /// CR-09: git's own message comes back when it refuses, here for a branch checked out in another worktree.
    @Test func gitSaysWhyItWontSwitchToABranchCheckedOutElsewhere() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        try repo.git("branch", "feature")
        try repo.git("worktree", "add", "-q", repo.root.deletingLastPathComponent().appending(path: "other").path, "feature")
        let repository = try await git.inspect(repo.root).repository

        let error = await #expect(throws: GitError.self) {
            try await git.switchBranch(to: Ref(kind: .branch, name: "feature"), in: repository)
        }
        guard case .failed("switch", let message) = error else {
            Issue.record("unexpected \(String(describing: error))")
            return
        }
        #expect(message.contains("'feature'") && message.contains("worktree"))
        #expect(try await git.inspect(repo.root).head == .branch("main"))
    }
}
