import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct ScopeTests {
    let git = Git(runner: SubprocessRunner())

    /// "base", then: main's "local work", origin/main's "remote work" (main tracks it), and feat/x's "feature".
    func repository() throws -> Fixture {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        try repo.git("switch", "-q", "-c", "remote")
        try repo.commit("remote work", date: 1_700_000_100)
        try repo.git("update-ref", "refs/remotes/origin/main", "HEAD")
        try repo.git("switch", "-q", "-c", "feat/x", "main")
        try repo.commit("feature", date: 1_700_000_200)
        try repo.git("switch", "-q", "main")
        try repo.git("branch", "-q", "-D", "remote")
        try repo.commit("local work", date: 1_700_000_300)
        try repo.git("remote", "add", "origin", "https://example.com/octo/hello.git")
        try repo.git("config", "branch.main.remote", "origin")
        try repo.git("config", "branch.main.merge", "refs/heads/main")
        return repo
    }

    func subjects(_ scope: GraphScope, _ info: RepositoryInfo) async throws -> [String]? {
        guard let walk = try await git.walk(scope, in: info) else { return nil }
        return try await git.log(info.repository, walk: walk).map(\.subject)
    }

    /// HEAD's branch comes with its upstream, so the unpulled commit stays; other branches' commits go.
    @Test func eachScopeWalksItsBranchesOnly() async throws {
        let repo = try repository()
        let info = try await git.inspect(repo.root)

        #expect(try await git.walk(.all, in: info) == ["--branches", "--remotes", "--"])
        #expect(Set(try await subjects(.all, info) ?? []) == ["base", "remote work", "feature", "local work"])

        #expect(try await git.walk(.head, in: info) == ["HEAD", "refs/remotes/origin/main", "--"])
        #expect(Set(try await subjects(.head, info) ?? []) == ["base", "remote work", "local work"])

        let feature = Ref(kind: .branch, name: "feat/x")
        #expect(try await git.walk(.branch(feature), in: info) == ["refs/heads/feat/x", "--"])
        #expect(try await subjects(.branch(feature), info) == ["feature", "base"])

        let remote = Ref(kind: .remoteBranch, name: "origin/main")
        #expect(try await subjects(.branch(remote), info) == ["remote work", "base"])
    }

    /// A deleted branch and an unborn one have nothing to walk; a detached HEAD walks itself.
    @Test func nothingToWalkIsNil() async throws {
        let repo = try repository()
        let info = try await git.inspect(repo.root)
        #expect(try await git.walk(.branch(Ref(kind: .branch, name: "gone")), in: info) == nil)
        #expect(try await git.walk(.branch(Ref(kind: .tag, name: "v1")), in: info) == nil)

        try repo.git("switch", "-q", "--detach", "feat/x")
        #expect(try await git.walk(.head, in: try await git.inspect(repo.root)) == ["HEAD", "--"])

        let empty = try Fixture()
        #expect(try await git.walk(.head, in: try await git.inspect(empty.root)) == nil)
    }

    /// `refs/heads/feat` would match `refs/heads/feat/x` as a pattern; only the branch itself counts.
    @Test func anUpstreamBelongsToItsBranchOnly() async throws {
        let repo = try repository()
        try repo.git("config", "branch.feat/x.remote", "origin")
        try repo.git("config", "branch.feat/x.merge", "refs/heads/main")
        let repository = try await git.inspect(repo.root).repository

        #expect(try await git.upstreamRef(ofBranch: "feat/x", in: repository) == "refs/remotes/origin/main")
        #expect(try await git.upstreamRef(ofBranch: "feat", in: repository) == nil)
    }
}
