import Diff
import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct FileHistoryTests {
    let git = Git(runner: SubprocessRunner())

    /// `a.txt` is created, edited on line 2, renamed to `b file.txt`, then edited on line 4; `other.txt` changes in between.
    func repository() throws -> Fixture {
        let repo = try Fixture()
        try repo.write(Data("l1\nl2\nl3\nl4\nl5\n".utf8), to: "a.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "create", date: 1_700_000_000)
        try repo.write(Data("l1\nL2\nl3\nl4\nl5\n".utf8), to: "a.txt")
        try repo.git("commit", "-q", "-am", "edit line 2", date: 1_700_000_100)
        try repo.commit("unrelated", file: "other.txt", date: 1_700_000_200)
        try repo.git("mv", "a.txt", "b file.txt")
        try repo.git("commit", "-q", "-m", "rename", date: 1_700_000_300)
        try repo.write(Data("l1\nL2\nl3\nL4\nl5\n".utf8), to: "b file.txt")
        try repo.git("commit", "-q", "-am", "edit line 4", date: 1_700_000_400)
        return repo
    }

    @Test func aFileHistoryFollowsRenames() async throws {
        let repo = try repository()
        let repository = try await git.inspect(repo.root).repository

        let history = try await git.fileHistory(of: "b file.txt", in: repository)

        #expect(history.map(\.commit.subject) == ["edit line 4", "rename", "edit line 2", "create"])
        #expect(history.map(\.change.path) == ["b file.txt", "b file.txt", "a.txt", "a.txt"])
        #expect(history[1].change.status == .renamed)
        #expect(history[1].change.previousPath == "a.txt")
        #expect(history[3].change.status == .added)

        let page = try await git.fileHistory(of: "b file.txt", in: repository, skip: 1, limit: 2)
        #expect(page.map(\.commit.subject) == ["rename", "edit line 2"])
    }

    @Test func aLineHistoryKeepsOnlyCommitsThatTouchedTheLines() async throws {
        let repo = try repository()
        let repository = try await git.inspect(repo.root).repository

        let history = try await git.lineHistory(of: "b file.txt", lines: 2...2, in: repository)

        #expect(history.map(\.commit.subject) == ["edit line 2", "create"])
        let edit = history[0].hunks.flatMap(\.lines)
        #expect(edit.filter { $0.kind == .deletion }.map(\.text) == ["l2"])
        #expect(edit.filter { $0.kind == .addition }.map(\.text) == ["L2"])
        #expect(history[1].hunks.flatMap(\.lines).map(\.text) == ["l2"])
    }
}
