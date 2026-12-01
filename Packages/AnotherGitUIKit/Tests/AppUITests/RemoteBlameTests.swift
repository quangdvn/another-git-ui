import Foundation
import GitEngine
import GitHubAPI
import Testing
@testable import AppUI

@Suite struct RemoteBlameTests {
    @Test func gitHubRangesBecomeTheRowsOfALocalBlame() {
        let pullRequest = CommitPullRequest(number: 15, title: "feat: graph", url: URL(string: "https://github.com/octo/app/pull/15")!, state: "MERGED")
        let new = RemoteCommit(id: "new", headline: "feat: graph", authorName: "Ada", authoredDate: .now, url: URL(string: "https://github.com/octo/app/commit/new")!, pullRequest: pullRequest)
        let old = RemoteCommit(id: "old", headline: "chore: start", authorName: "Linus", authoredDate: .distantPast, url: URL(string: "https://github.com/octo/app/commit/old")!)
        let blame = RemoteBlame(text: "a\r\nb\r\nc\r\n", ranges: [
            RemoteBlame.Range(lines: 1...1, age: 1, commit: old),
            RemoteBlame.Range(lines: 2...3, age: 10, commit: new),
        ])

        let owners = blame.owners(path: "README.md")

        #expect(blame.lines == ["a", "b", "c"])
        #expect(owners.map { $0?.commit.id } == ["old", "new", "new"])
        #expect(owners[1]?.lines == 2..<4)
        #expect(blame.ages == ["old": 1, "new": 10])
        #expect(blame.pullRequests == ["new": pullRequest])
    }
}
