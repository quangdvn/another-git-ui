import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct CompareTests {
    let git = Git(runner: SubprocessRunner())

    /// main and feature fork after "base": main gets "main work", feature gets two commits, one of them adding a file.
    func repository() throws -> Fixture {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        try repo.git("tag", "v1")
        try repo.git("switch", "-q", "-c", "feature")
        try repo.commit("feature one", file: "feature.txt", date: 1_700_000_100)
        try repo.commit("feature two", file: "more.txt", date: 1_700_000_200)
        try repo.git("switch", "-q", "main")
        try repo.commit("main work", file: "main.txt", date: 1_700_000_300)
        return repo
    }

    @Test func refsComeNewestFirstWithTheCheckedOutBranchMarked() async throws {
        let repo = try repository()
        let repository = try await git.inspect(repo.root).repository

        let refs = try await git.refs(in: repository)

        #expect(refs == [Ref(kind: .branch, name: "main", isHead: true), Ref(kind: .branch, name: "feature"), Ref(kind: .tag, name: "v1")])
    }

    @Test func aComparisonShowsBothSidesAndTheChangesSinceTheyForked() async throws {
        let repo = try repository()
        let repository = try await git.inspect(repo.root).repository

        let comparison = try await git.compare(Ref(kind: .branch, name: "main"), Ref(kind: .branch, name: "feature"), in: repository)

        #expect(comparison.ahead == 2)
        #expect(comparison.behind == 1)
        #expect(comparison.aheadCommits.map(\.subject) == ["feature two", "feature one"])
        #expect(comparison.behindCommits.map(\.subject) == ["main work"])
        // main's own change isn't part of what the feature brings in.
        #expect(comparison.files.map(\.path).sorted() == ["feature.txt", "more.txt"])
        #expect(comparison.files.allSatisfy { $0.status == .added && $0.hunks?.isEmpty == false })
        #expect(comparison.hasMergeBase)
    }

    @Test func unrelatedHistoriesHaveNoMergeBase() async throws {
        let repo = try repository()
        try repo.git("switch", "-q", "--orphan", "pages")
        try repo.commit("site", file: "index.html", date: 1_700_000_400)
        let repository = try await git.inspect(repo.root).repository

        let comparison = try await git.compare(Ref(kind: .branch, name: "main"), Ref(kind: .branch, name: "pages"), in: repository)

        #expect(!comparison.hasMergeBase)
        #expect(comparison.files.isEmpty)
        #expect(comparison.ahead == 1)
    }
}
