import Diff
import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct CommitDetailTests {
    let git = Git(runner: SubprocessRunner())

    func newest(_ repo: Fixture) async throws -> (Commit, Repository) {
        let info = try await git.inspect(repo.root)
        return (try #require(try await git.log(info).first), info.repository)
    }

    static func texts(_ file: ChangedFile?, _ kind: DiffLine.Kind) -> [String] {
        (file?.hunks ?? []).flatMap(\.lines).filter { $0.kind == kind }.map(\.text)
    }

    @Test func aCommitShowsItsChangesAgainstItsParent() async throws {
        let repo = try Fixture()
        try repo.write(Data("one\ntwo\nthree\nfour\nfive\n".utf8), to: "notes.txt")
        try repo.write(Data("gone\n".utf8), to: "old.txt")
        try repo.write(Data("a\n".utf8), to: "keep me.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "base", date: 1_700_000_000)
        try repo.git("mv", "notes.txt", "renamed.txt")
        try repo.write(Data("one\ntwo\nthree\nfour\nfive\nsix\n".utf8), to: "renamed.txt")
        try repo.git("rm", "-q", "old.txt")
        try repo.write(Data("a\nb\n".utf8), to: "keep me.txt")
        try repo.write(Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00, 0x01]), to: "image.bin")
        try repo.write(Data("x\r\ny\r\n".utf8), to: "windows.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "change", "-m", "Why it changed.", date: 1_700_000_100)
        let (commit, repository) = try await newest(repo)

        let detail = try await git.detail(of: commit, in: repository)

        let files = Dictionary(uniqueKeysWithValues: detail.files.map { ($0.path, $0) })
        #expect(Set(files.keys) == ["renamed.txt", "old.txt", "keep me.txt", "image.bin", "windows.txt"])
        #expect(files["renamed.txt"]?.status == .renamed)
        #expect(files["renamed.txt"]?.previousPath == "notes.txt")
        #expect(Self.texts(files["renamed.txt"], .addition) == ["six"])
        #expect(files["renamed.txt"].map { [$0.additions, $0.deletions] } == [1, 0])
        #expect(files["old.txt"]?.status == .deleted)
        #expect(Self.texts(files["old.txt"], .deletion) == ["gone"])
        #expect(files["keep me.txt"]?.status == .modified)
        #expect(Self.texts(files["keep me.txt"], .addition) == ["b"])
        #expect(files["image.bin"]?.status == .added)
        #expect(files["image.bin"]?.hunks == nil)
        #expect(files["image.bin"]?.isBinary == true)
        #expect(Self.texts(files["windows.txt"], .addition) == ["x", "y"])
        #expect(files["windows.txt"]?.additions == 2)
        #expect(detail.body == "Why it changed.")
        #expect(detail.committerName == "Ada")
        #expect(detail.committerDate == Date(timeIntervalSince1970: 1_700_000_100))
        #expect(!detail.isPatchTooLarge)
    }

    @Test func aMergeShowsWhatItBroughtIn() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        try repo.git("switch", "-q", "-c", "side")
        try repo.commit("side", date: 1_700_000_100)
        try repo.git("switch", "-q", "main")
        try repo.commit("main", date: 1_700_000_200)
        try repo.git("merge", "-q", "--no-ff", "-m", "merge side", "side", date: 1_700_000_300)
        let (merge, repository) = try await newest(repo)

        let detail = try await git.detail(of: merge, in: repository)

        #expect(merge.parents.count == 2)
        #expect(detail.files.map(\.path) == ["side.txt"])
    }

    @Test func aRootCommitAddsEverything() async throws {
        let repo = try Fixture()
        try repo.write(Data("hello\n".utf8), to: "README.md")
        try repo.write(Data("print(1)\n".utf8), to: "src/main.py")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "first", date: 1_700_000_000)
        let (root, repository) = try await newest(repo)

        let detail = try await git.detail(of: root, in: repository)

        #expect(detail.files.map(\.path).sorted() == ["README.md", "src/main.py"])
        #expect(detail.files.allSatisfy { $0.status == .added })
        #expect(detail.body.isEmpty)
    }

    @Test func aPatchPastTheLimitListsFilesWithoutDiffs() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        try repo.commit("big", file: "big.txt", date: 1_700_000_100)
        let (commit, repository) = try await newest(repo)

        let detail = try await git.detail(of: commit, in: repository, patchLimit: 16)

        #expect(detail.isPatchTooLarge)
        #expect(detail.files.map(\.path) == ["big.txt"])
        #expect(detail.files.first?.hunks == nil)
    }
}
