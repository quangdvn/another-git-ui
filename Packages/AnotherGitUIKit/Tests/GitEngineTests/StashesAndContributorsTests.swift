import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct StashesAndContributorsTests {
    let git = Git(runner: SubprocessRunner())

    /// M8 step 3: each stash with the commit it was made on; one made with `-u` also holds the untracked files, read
    /// as a root commit of their own.
    @Test func listsStashesWithTheirChangesAndUntrackedFiles() async throws {
        let repo = try Fixture()
        try repo.commit("one", file: "a.txt", date: 1_700_000_000)
        let base = try repo.git("rev-parse", "HEAD")
        try repo.write(Data("one\ntwo\n".utf8), to: "a.txt")
        try repo.write(Data("mới\n".utf8), to: "ghi chú.txt")
        try repo.git("stash", "push", "-q", "-u", "-m", "keep this", date: 1_700_000_100)
        try repo.write(Data("one\nthree\n".utf8), to: "a.txt")
        try repo.git("stash", "push", "-q", date: 1_700_000_200)
        let repository = try await git.inspect(repo.root).repository

        let stashes = try await git.stashes(in: repository)

        #expect(stashes.map(\.name) == ["stash@{0}", "stash@{1}"])
        #expect(stashes.map(\.message) == ["WIP on main: \(base.prefix(7)) one", "On main: keep this"])
        #expect(stashes.map(\.hasUntrackedFiles) == [false, true])
        #expect(stashes.map { $0.parents.first } == [base, base])
        #expect(stashes.map(\.date) == [Date(timeIntervalSince1970: 1_700_000_200), Date(timeIntervalSince1970: 1_700_000_100)])

        let kept = try await git.changes(of: stashes[1], in: repository)
        #expect(kept.files.map(\.path) == ["a.txt"])
        #expect(kept.files.first?.additions == 1)
        #expect(kept.untracked.map(\.path) == ["ghi chú.txt"])
        #expect(kept.untracked.first?.status == .added)
        #expect(kept.untracked.first?.hunks?.first?.lines.map(\.text) == ["mới"])
        let newest = try await git.changes(of: stashes[0], in: repository)
        #expect(newest.files.map(\.path) == ["a.txt"])
        #expect(newest.untracked.isEmpty)
    }

    @Test func noStashesInARepositoryWithoutThemOrABareOne() async throws {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        let bare = repo.root.deletingLastPathComponent().appending(path: "hello.git")
        try repo.git("clone", "-q", "--bare", repo.root.path, bare.path)

        #expect(try await git.stashes(in: git.inspect(repo.root).repository).isEmpty)
        #expect(try await git.stashes(in: git.inspect(bare).repository).isEmpty)
    }

    /// M8 step 3: people by their commits on HEAD, `.mailmap` merging an old address, each with their newest commit.
    @Test func countsContributorsUnderTheirMailmapIdentity() async throws {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        try repo.git("commit", "-q", "--allow-empty", "-m", "old address", "--author=Ada L <ada@old.example>", date: 1_700_000_100)
        try repo.git("commit", "-q", "--allow-empty", "-m", "grace", "--author=Grace <grace@example.com>", date: 1_700_000_200)
        try repo.write(Data("Ada <ada@example.com> <ada@old.example>\n".utf8), to: ".mailmap")
        try repo.git("add", ".mailmap")
        try repo.git("commit", "-q", "-m", "mailmap", date: 1_700_000_300)
        let newest = try repo.git("rev-parse", "HEAD")
        let grace = try repo.git("rev-parse", "HEAD~1")

        let contributors = try await git.contributors(in: git.inspect(repo.root).repository)

        #expect(contributors.map(\.name) == ["Ada", "Grace"])
        #expect(contributors.map(\.email) == ["ada@example.com", "grace@example.com"])
        #expect(contributors.map(\.commits) == [3, 1])
        #expect(contributors.map(\.newestCommit) == [newest, grace])
        #expect(contributors.map(\.newestDate) == [Date(timeIntervalSince1970: 1_700_000_300), Date(timeIntervalSince1970: 1_700_000_200)])
    }

    @Test func noContributorsWithoutCommits() async throws {
        let repo = try Fixture()

        #expect(try await git.contributors(in: git.inspect(repo.root).repository).isEmpty)
    }
}
