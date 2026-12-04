import Foundation
@testable import GitEngine
import Shell
import Testing

/// M8 step 7: the commits a timeline draws, with who wrote them, when, and their size.
@Suite struct TimelineTests {
    let git = Git(runner: SubprocessRunner())

    /// HEAD's newest commits, a merge sized against its first parent, authors after `.mailmap`, and the rest counted
    /// as more.
    @Test func readsHeadsNewestCommitsWithTheirSizes() async throws {
        let repo = try Fixture()
        try repo.write(Data("Ada <ada@example.com> <ada@old.example>\n".utf8), to: ".mailmap")
        try repo.commit("one", date: 1_700_000_000)
        try repo.git("checkout", "-q", "-b", "topic")
        try repo.write(Data("a\nb\n".utf8), to: "topic.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "topic", "--author=Ada L <ada@old.example>", date: 1_700_000_100)
        try repo.git("checkout", "-q", "main")
        try repo.write(Data("x\ny\nz\n".utf8), to: "grace.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "grace", "--author=Grace <grace@example.com>", date: 1_700_000_200)
        try repo.git("merge", "-q", "--no-ff", "-m", "Merge topic", "topic", date: 1_700_000_300)

        let repository = try await git.inspect(repo.root).repository
        let (commits, isTruncated) = try await git.timeline(repository, limit: 10)
        #expect(!isTruncated)
        #expect(commits.map(\.subject) == ["Merge topic", "grace", "topic", "one"])
        #expect(commits.map(\.authorName) == ["Ada", "Grace", "Ada", "Ada"])
        #expect(commits.map(\.authorEmail) == ["ada@example.com", "grace@example.com", "ada@example.com", "ada@example.com"])
        #expect(commits.map(\.size) == [
            ChangeSize(added: 2, deleted: 0, files: 1), ChangeSize(added: 3, deleted: 0, files: 1),
            ChangeSize(added: 2, deleted: 0, files: 1), ChangeSize(added: 2, deleted: 0, files: 2),
        ])
        #expect(commits.first?.date == Date(timeIntervalSince1970: 1_700_000_300))

        let newest = try await git.timeline(repository, limit: 2)
        #expect(newest.commits.map(\.subject) == ["Merge topic", "grace"])
        #expect(newest.isTruncated)
    }

    /// A file's commits follow it across a rename and leave out the others.
    @Test func followsAFileAcrossARename() async throws {
        let repo = try Fixture()
        try repo.write(Data("1\n2\n3\n".utf8), to: "old name.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "add", date: 1_700_000_000)
        try repo.commit("other", date: 1_700_000_100)
        try repo.git("mv", "old name.txt", "new name.txt")
        try repo.write(Data("1\n2\n3\n4\n".utf8), to: "new name.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "rename", date: 1_700_000_200)

        let repository = try await git.inspect(repo.root).repository
        let (commits, isTruncated) = try await git.timeline(repository, path: "new name.txt", limit: 100)
        #expect(!isTruncated)
        #expect(commits.map(\.subject) == ["rename", "add"])
        #expect(commits.map(\.size) == [ChangeSize(added: 1, deleted: 0, files: 1), ChangeSize(added: 3, deleted: 0, files: 1)])
    }

    /// On an orphan branch HEAD has no commits, but a file's history opened from a commit still has its own (review).
    @Test func aRevisionOtherThanHeadIsReadWhileHeadIsUnborn() async throws {
        let repo = try Fixture()
        try repo.commit("one", file: "a.txt", date: 1_700_000_000)
        try repo.commit("two", file: "a.txt", date: 1_700_000_100)
        let main = try repo.git("rev-parse", "HEAD")
        try repo.git("switch", "-q", "--orphan", "gh-pages")

        let repository = try await git.inspect(repo.root).repository
        #expect(try await git.timeline(repository, limit: 10).commits.isEmpty)
        #expect(try await git.timeline(repository, path: "a.txt", from: main, limit: 10).commits.map(\.subject) == ["two", "one"])
    }

    @Test func aRepositoryWithoutCommitsHasNone() async throws {
        let repo = try Fixture()
        let (commits, isTruncated) = try await git.timeline(git.inspect(repo.root).repository, limit: 10)
        #expect(commits.isEmpty)
        #expect(!isTruncated)
    }
}
