import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct TagsAndFilesTests {
    let git = Git(runner: SubprocessRunner())

    /// Lightweight and annotated tags, a tag of a tree, and files with a space and an accent in their names.
    @Test func tagsAndFilesForThePalette() async throws {
        let repo = try Fixture()
        try repo.commit("one", file: "docs/My File.md", date: 1_700_000_000)
        try repo.git("tag", "v1")
        try repo.commit("two", file: "src/é.swift", date: 1_700_000_100)
        try repo.git("tag", "-a", "v2", "-m", "Release two", date: 1_700_000_200)
        try repo.git("tag", "tree-tag", "HEAD^{tree}")
        let head = try repo.git("rev-parse", "HEAD")
        let first = try repo.git("rev-parse", "HEAD~1")
        let repository = Repository(path: repo.root.path)

        #expect(try await git.tags(in: repository) == [
            Tag(name: "v2", commit: head, date: Date(timeIntervalSince1970: 1_700_000_200), message: "Release two"),
            Tag(name: "v1", commit: first, date: Date(timeIntervalSince1970: 1_700_000_000)),
        ])
        #expect(try await git.trackedFiles(in: repository) == ["docs/My File.md", "src/é.swift"])
    }

    @Test func aBranchWithNoCommitsHasNoFilesOrTags() async throws {
        let repo = try Fixture()
        let repository = Repository(path: repo.root.path)
        #expect(try await git.trackedFiles(in: repository).isEmpty)
        #expect(try await git.tags(in: repository).isEmpty)
    }

    /// The Branches tab (M8): HEAD's branch ahead of and behind its upstream, one without an upstream checked out in a
    /// worktree, one whose upstream is gone, and remote branches, the remote's `HEAD` left out.
    @Test func branchesWithTheirStateAndLastCommit() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        try repo.git("switch", "-q", "-c", "remote-work")
        try repo.commit("remote work", date: 1_700_000_100)
        try repo.git("update-ref", "refs/remotes/origin/main", "HEAD")
        try repo.git("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
        try repo.git("switch", "-q", "main")
        try repo.git("branch", "-q", "-D", "remote-work")
        try repo.commit("local work", date: 1_700_000_300)
        try repo.git("remote", "add", "origin", "https://example.com/octo/hello.git")
        try repo.git("config", "branch.main.remote", "origin")
        try repo.git("config", "branch.main.merge", "refs/heads/main")
        try repo.git("branch", "feature", "HEAD~1")
        try repo.git("branch", "old", "HEAD~1")
        try repo.git("config", "branch.old.remote", "origin")
        try repo.git("config", "branch.old.merge", "refs/heads/old")
        let worktree = repo.root.deletingLastPathComponent().appending(path: "feature-tree").path
        try repo.git("worktree", "add", "-q", worktree, "feature")

        let infos = try await git.branchInfos(in: Repository(path: repo.root.path))
        #expect(infos.map(\.ref) == [
            Ref(kind: .branch, name: "main", isHead: true), Ref(kind: .remoteBranch, name: "origin/main"),
            Ref(kind: .branch, name: "feature"), Ref(kind: .branch, name: "old"),
        ])
        #expect(infos[0].tracking == .tracking(upstream: "origin/main", ahead: 1, behind: 1))
        #expect(infos[0].subject == "local work")
        #expect(infos[0].author == "Ada")
        #expect(infos[0].date == Date(timeIntervalSince1970: 1_700_000_300))
        #expect(infos[0].worktree == repo.realPath)
        #expect(infos[1].tracking == nil)
        #expect(infos[2].tracking == .noUpstream)
        #expect(infos[2].worktree == Git.resolved(worktree))
        #expect(infos[3].tracking == .gone(upstream: "origin/old"))
        #expect(infos[3].worktree == nil)
    }
}
