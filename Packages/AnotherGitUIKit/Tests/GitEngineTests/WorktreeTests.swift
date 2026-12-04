import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct WorktreeTests {
    let git = Git(runner: SubprocessRunner())

    @Test func aPullRequestChecksOutIntoADetachedWorktreeAndCanBeRemoved() async throws {
        let origin = try Fixture("origin")
        try origin.commit("base", date: 1_700_000_000)
        let clone = origin.root.deletingLastPathComponent().appending(path: "clone")
        try origin.git("clone", "-q", origin.root.path, clone.path)
        try origin.git("switch", "-q", "-c", "feature")
        try origin.commit("pr work", date: 1_700_000_100)
        try origin.git("update-ref", "refs/pull/7/head", "HEAD")
        let repository = try await git.inspect(clone).repository
        let directory = clone.deletingLastPathComponent().appending(path: "worktrees/pr-7").path

        let commit = try await git.fetchPullRequest(7, from: "origin", in: repository)
        try await git.checkOutWorktree(at: directory, commit: commit, in: repository)

        #expect(commit == (try origin.git("rev-parse", "HEAD")))
        let worktrees = try await git.worktrees(in: repository)
        let added = try #require(worktrees.first { $0.path == Git.resolved(directory) })
        #expect(added.head == commit)
        #expect(added.branch == nil)
        #expect(worktrees.first?.branch == "main")
        // No branch or tag appears in the clone.
        #expect(try Fixture.refs(in: clone) == ["refs/heads/main", "refs/remotes/origin/HEAD", "refs/remotes/origin/main"])

        // Checking out the pull request again moves the same worktree to its new head.
        try origin.commit("more pr work", date: 1_700_000_200)
        try origin.git("update-ref", "refs/pull/7/head", "HEAD")
        let newer = try await git.fetchPullRequest(7, from: "origin", in: repository)
        try await git.checkOutWorktree(at: directory, commit: newer, in: repository)
        #expect(try await git.worktrees(in: repository).first { $0.path == Git.resolved(directory) }?.head == newer)

        try await git.removeWorktree(at: directory, in: repository)
        #expect(!FileManager.default.fileExists(atPath: directory))
        #expect(try await git.worktrees(in: repository).count == 1)
    }

    /// M8 review: a bare repository lists itself first, with no files and no HEAD, so the Worktrees tab can't jump to it.
    @Test func aBareRepositoryListsItselfAsBare() async throws {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        let bare = repo.root.deletingLastPathComponent().appending(path: "hello.git")
        let linked = repo.root.deletingLastPathComponent().appending(path: "linked")
        try repo.git("clone", "-q", "--bare", repo.root.path, bare.path)
        try repo.git("--git-dir=\(bare.path)", "worktree", "add", "-q", linked.path, "main")
        let repository = try await git.inspect(bare).repository

        let worktrees = try await git.worktrees(in: repository)

        #expect(worktrees.map(\.path) == [Git.resolved(bare.path), Git.resolved(linked.path)])
        #expect(worktrees.map(\.isBare) == [true, false])
        #expect(worktrees.first?.head == "")
        #expect(worktrees.last?.branch == "main")
        #expect(worktrees.last?.head == (try repo.git("rev-parse", "HEAD")))
    }

    /// Opt-in (`AGUI_LIVE=1`): the same commands against GitHub, on a blobless clone of this SHA-256 repository.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE"] == "1"))
    func aRealPullRequestChecksOutFromGitHub() async throws {
        let folder = try Fixture("live", initialize: false)
        let clone = folder.root.appending(path: "another-git-ui")
        try folder.git("clone", "-q", "--filter=blob:none", "--no-checkout", "https://github.com/quangdvn/another-git-ui.git", clone.path)
        let repository = try await git.inspect(clone).repository
        let directory = folder.root.appending(path: "worktrees/pr-20").path

        let started = ContinuousClock.now
        let commit = try await git.fetchPullRequest(20, from: "origin", in: repository)
        try await git.checkOutWorktree(at: directory, commit: commit, in: repository)
        print("live: pull/20/head \(commit.prefix(12)) (\(commit.count) hex) checked out in \(ContinuousClock.now - started)")

        #expect(commit.count == 64)
        #expect(try await git.worktrees(in: repository).contains { $0.path == Git.resolved(directory) && $0.head == commit })
        #expect(FileManager.default.fileExists(atPath: "\(directory)/README.md"))
        try await git.removeWorktree(at: directory, in: repository)
    }

    @Test func aCommitGraphIsWrittenOnRequest() async throws {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        let repository = try await git.inspect(repo.root).repository

        #expect(try await !git.hasCommitGraph(repository))
        #expect(try await !git.isTreelessClone(repository))
        try await git.writeCommitGraph(repository, changedPaths: true)
        #expect(try await git.hasCommitGraph(repository))

        try repo.git("config", "remote.origin.partialclonefilter", "tree:0")
        #expect(try await git.isTreelessClone(repository))
    }
}

extension Fixture {
    /// Every ref in the repository at `url`, sorted.
    static func refs(in url: URL) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Git.defaultPath)
        process.arguments = ["-C", url.path, "for-each-ref", "--format=%(refname)"]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init).sorted()
    }
}
