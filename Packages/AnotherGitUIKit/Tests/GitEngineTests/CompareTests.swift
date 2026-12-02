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
        let feature = Ref(kind: .branch, name: "feature")

        let comparison = try await git.compare(Ref(kind: .branch, name: "main"), feature, in: repository)
        let mergeBase = try #require(comparison.mergeBase)
        let (files, isPatchTooLarge) = try await git.changes(from: mergeBase, to: feature, in: repository)

        #expect(comparison.ahead == 2)
        #expect(comparison.behind == 1)
        #expect(comparison.aheadCommits.map(\.subject) == ["feature two", "feature one"])
        #expect(comparison.behindCommits.map(\.subject) == ["main work"])
        // The files come second (BF-12).
        #expect(comparison.files == nil)
        #expect(mergeBase == (try repo.git("rev-parse", "v1")))
        // main's own change isn't part of what the feature brings in.
        #expect(files.map(\.path).sorted() == ["feature.txt", "more.txt"])
        #expect(files.allSatisfy { $0.status == .added && $0.hunks?.isEmpty == false && $0.additions == 1 })
        #expect(!isPatchTooLarge)
    }

    /// BF-12 (QA F7): past the patch limit, files keep their line counts and only binary files are called binary.
    @Test func aPatchPastTheLimitKeepsEachFilesCounts() async throws {
        let repo = try repository()
        try repo.git("switch", "-q", "feature")
        try repo.write(Data("one\ntwo\nthree\n".utf8), to: "lines.txt")
        try repo.write(Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00, 0x01]), to: "image.bin")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "more", date: 1_700_000_250)
        let repository = try await git.inspect(repo.root).repository
        let feature = Ref(kind: .branch, name: "feature")
        let mergeBase = try #require(try await git.compare(Ref(kind: .branch, name: "main"), feature, in: repository).mergeBase)

        let (files, isPatchTooLarge) = try await git.changes(from: mergeBase, to: feature, in: repository, patchLimit: 16)

        let byPath = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
        #expect(isPatchTooLarge)
        #expect(files.allSatisfy { $0.hunks == nil })
        #expect(byPath["lines.txt"]?.additions == 3)
        #expect(byPath["lines.txt"]?.isBinary == false)
        #expect(byPath["feature.txt"]?.additions == 1)
        #expect(byPath["image.bin"]?.isBinary == true)
    }

    @Test func unrelatedHistoriesHaveNoMergeBase() async throws {
        let repo = try repository()
        try repo.git("switch", "-q", "--orphan", "pages")
        try repo.commit("site", file: "index.html", date: 1_700_000_400)
        let repository = try await git.inspect(repo.root).repository

        let comparison = try await git.compare(Ref(kind: .branch, name: "main"), Ref(kind: .branch, name: "pages"), in: repository)

        #expect(!comparison.hasMergeBase)
        #expect(comparison.ahead == 1)
    }
}
