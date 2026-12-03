import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct JumpTests {
    let git = Git(runner: SubprocessRunner())

    /// main has "one" and "two"; `origin/main` is three commits further on, and main tracks it, as after a fetch.
    func behindOriginMain() throws -> Fixture {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        try repo.commit("two", date: 1_700_000_100)
        try repo.git("switch", "-q", "-c", "work")
        for (index, name) in ["three", "four", "five"].enumerated() {
            try repo.commit(name, date: 1_700_000_200 + index * 100)
        }
        try repo.git("update-ref", "refs/remotes/origin/main", "work")
        try repo.git("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
        try repo.git("switch", "-q", "main")
        try repo.git("branch", "-q", "-D", "work")
        try repo.git("remote", "add", "origin", "https://example.com/octo/hello.git")
        try repo.git("config", "branch.main.remote", "origin")
        try repo.git("config", "branch.main.merge", "refs/heads/main")
        return repo
    }

    /// F16: HEAD isn't the walk's first commit when it's behind `origin/main`; its place is found, and its upstream and
    /// merge base are the commits git says.
    @Test func headBehindOriginMainIsFoundPastTheNewerCommits() async throws {
        let repo = try behindOriginMain()
        let info = try await git.inspect(repo.root)
        let head = try repo.git("rev-parse", "HEAD")
        let upstream = try repo.git("rev-parse", "origin/main")

        #expect(try await git.commit(for: .head, in: info) == head)
        #expect(try await git.position(of: head, in: info) == 3)
        #expect(try await git.commit(for: .upstream, in: info) == upstream)
        #expect(try await git.position(of: upstream, in: info) == 0)
        #expect(try await git.commit(for: .mergeBase, in: info) == head)
        #expect(await git.defaultBranchName(in: info.repository) == "origin/main")
    }

    @Test func aDetachedHeadIsPartOfTheWalk() async throws {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        try repo.git("switch", "-q", "--detach")
        try repo.commit("only on HEAD", date: 1_700_000_100)
        let info = try await git.inspect(repo.root)
        let head = try #require(try await git.commit(for: .head, in: info))

        #expect(head == (try repo.git("rev-parse", "HEAD")))
        #expect(try await git.position(of: head, in: info) == 0)
    }

    /// A date between two commits finds the older one; a date before the first finds nothing.
    @Test func aDateFindsTheNewestCommitMadeByThen() async throws {
        let repo = try Fixture()
        try repo.commit("monday", date: 1_700_000_000)
        try repo.commit("wednesday", date: 1_700_000_000 + 2 * 86_400)
        let info = try await git.inspect(repo.root)
        let monday = try repo.git("rev-parse", "HEAD~1")

        #expect(try await git.commit(for: .date(Date(timeIntervalSince1970: 1_700_000_000 + 86_400)), in: info) == monday)
        #expect(try await git.commit(for: .date(Date(timeIntervalSince1970: 1_600_000_000)), in: info) == nil)
    }

    /// Without a remote, the default branch is the local main; an annotated tag peels to its commit; what doesn't name a
    /// commit, or would read as an option, finds nothing.
    @Test func revisionsResolveToCommitsAndTheRestToNothing() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        try repo.git("tag", "-a", "-m", "release", "v1")
        try repo.git("switch", "-q", "-c", "feature")
        try repo.commit("feature work", date: 1_700_000_100)
        let info = try await git.inspect(repo.root)
        let base = try repo.git("rev-parse", "main")

        #expect(try await git.commit(for: .revision("v1"), in: info) == base)
        #expect(try await git.commit(for: .mergeBase, in: info) == base)
        #expect(await git.defaultBranchName(in: info.repository) == "main")
        #expect(try await git.commit(for: .upstream, in: info) == nil)
        #expect(try await git.commit(for: .revision("nope"), in: info) == nil)
        #expect(try await git.commit(for: .revision("--all"), in: info) == nil)
    }

    @Test(arguments: [
        ("2026-12-01", JumpTarget.date(Date(timeIntervalSince1970: 1_796_169_599))),
        ("  main  ", .revision("main")),
        ("v1.0^{commit}", .revision("v1.0^{commit}")),
        ("2026-02-31", .revision("2026-02-31")),
    ])
    func jumpTextIsADateOrARevision(text: String, target: JumpTarget) {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        #expect(JumpTarget(text: text, calendar: utc) == target)
    }

    @Test(arguments: ["", "   ", "-x", "--all", "two words", "tab\there"])
    func textThatCantBeOneRevisionIsRefused(text: String) {
        #expect(JumpTarget(text: text) == nil)
    }
}
