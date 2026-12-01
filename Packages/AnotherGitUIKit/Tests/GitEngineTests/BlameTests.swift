import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct BlameTests {
    let git = Git(runner: SubprocessRunner())

    @Test func everyLineGetsTheCommitThatLastChangedIt() async throws {
        let repo = try Fixture()
        try repo.write(Data("l1\nl2\nl3\n".utf8), to: "a.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "one", date: 1_700_000_000)
        try repo.write(Data("l1\nL2\nl3\nl4\n".utf8), to: "a.txt")
        try repo.git("commit", "-q", "-am", "two", date: 1_700_000_100)
        try repo.git("mv", "a.txt", "b.txt")
        try repo.git("commit", "-q", "-m", "move", date: 1_700_000_200)
        let repository = try await git.inspect(repo.root).repository

        let lines = try await git.lines(of: "b.txt", at: "HEAD", in: repository)
        var owners: [Int: BlameRun] = [:]
        for try await run in git.blame("b.txt", at: "HEAD", in: repository) {
            for line in run.lines {
                owners[line] = run
            }
        }

        #expect(lines == ["l1", "L2", "l3", "l4"])
        #expect(owners.keys.sorted() == [1, 2, 3, 4])
        #expect([1, 2, 3, 4].map { owners[$0]?.commit.summary } == ["one", "two", "one", "two"])
        // Lines written before the rename carry the old path.
        #expect(owners[1]?.path == "a.txt")
        #expect(owners[2]?.commit.authorName == "Ada")
        #expect(owners[2]?.commit.authorDate == Date(timeIntervalSince1970: 1_700_000_100))
        let levels = Git.ageLevels([try #require(owners[1]?.commit), try #require(owners[2]?.commit)])
        #expect(levels[try #require(owners[1]?.commit.id)] == 1)
        #expect(levels[try #require(owners[2]?.commit.id)] == 10)
    }

    @Test func fileLinesComeWithoutTheirLineEndings() async throws {
        let repo = try Fixture()
        try repo.write(Data("x\r\ny\r\n\r\nlast".utf8), to: "windows.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "crlf", date: 1_700_000_000)

        let lines = try await git.lines(of: "windows.txt", at: "HEAD", in: try await git.inspect(repo.root).repository)

        #expect(lines == ["x", "y", "", "last"])
    }

    @Test func agesSpreadOverTenSteps() {
        let commits = (0..<20).map {
            BlameCommit(id: "\($0)", authorName: "", authorEmail: "", authorDate: .distantPast, committerDate: Date(timeIntervalSince1970: Double($0)), summary: "")
        }

        let levels = Git.ageLevels(commits)

        #expect(levels["0"] == 1)
        #expect(levels["10"] == 5)
        #expect(levels["19"] == 10)
        #expect(Set(levels.values) == Set(1...10))
    }
}
