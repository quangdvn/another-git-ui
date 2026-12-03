import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct WorkingChangesTests {
    let git = Git(runner: SubprocessRunner())

    @Test(arguments: [
        ("1 M. N... 100644 100644 100644 aaa bbb notes.txt", WorkingStatus(staged: 1, paths: ["notes.txt"])),
        ("1 .M N... 100644 100644 100644 aaa aaa my notes.txt", WorkingStatus(unstaged: 1, paths: ["my notes.txt"], unstagedPaths: ["my notes.txt"])),
        ("1 MM N... 100644 100644 100644 aaa bbb a.txt", WorkingStatus(staged: 1, unstaged: 1, paths: ["a.txt"], unstagedPaths: ["a.txt"])),
        ("2 R. N... 100644 100644 100644 aaa aaa R100 new name.txt\0old.txt", WorkingStatus(staged: 1, paths: ["new name.txt", "old.txt"])),
        ("u UU N... 100644 100644 100644 100644 aaa bbb ccc f.txt", WorkingStatus(conflicted: 1, paths: ["f.txt"], unstagedPaths: ["f.txt"])),
        ("? dir/\0? b.txt", WorkingStatus(untracked: 2, paths: ["dir/", "b.txt"], untrackedPaths: ["dir/", "b.txt"])),
        ("! build/", WorkingStatus()),
    ])
    func statusCountsEachKindOfChange(records: String, expected: WorkingStatus) {
        #expect(Git.parseStatus(Data((records + "\0").utf8)) == expected)
    }

    /// M7 step 4: staged, unstaged, untracked, renamed and binary files, each in its list with its diff. A file with
    /// staged and unstaged changes is in both lists.
    @Test func readsEveryKindOfUncommittedChange() async throws {
        let repo = try Fixture()
        try repo.write(Data("one\ntwo\n".utf8), to: "a.txt")
        try repo.write(Data("keep\n".utf8), to: "b.txt")
        try repo.write(Data("moved\n".utf8), to: "old.txt")
        try repo.write(Data([0, 1, 2, 3]), to: "logo.bin")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "base")
        try repo.write(Data("one\ntwo\nthree\n".utf8), to: "a.txt")
        try repo.git("add", "a.txt")
        try repo.git("mv", "old.txt", "new.txt")
        try repo.write(Data("one\n2\nthree\n".utf8), to: "a.txt")
        try repo.write(Data("keep\nmore\n".utf8), to: "b.txt")
        try repo.write(Data([0, 9, 9]), to: "logo.bin")
        try repo.write(Data("# Notes\r\nfirst\r\n".utf8), to: "with space.md")
        try repo.write(Data("inner\n".utf8), to: "dir/inner.txt")
        try repo.write(Data([0xFF, 0, 0xFE]), to: "image.png")
        try repo.write(Data(repeating: 0x61, count: Git.untrackedFileLimit + 1), to: "big.log")
        let repository = try await git.inspect(repo.root).repository

        let status = try await git.workingStatus(in: repository)
        let changes = try await git.workingChanges(status, in: repository)

        #expect(status == WorkingStatus(staged: 2, unstaged: 3, untracked: 4,
                                        paths: ["a.txt", "b.txt", "logo.bin", "new.txt", "old.txt", "with space.md", "dir/", "image.png", "big.log"],
                                        untrackedPaths: ["big.log", "dir/", "image.png", "with space.md"], unstagedPaths: ["a.txt", "b.txt", "logo.bin"]))
        #expect(changes.staged.map(\.path) == ["a.txt", "new.txt"])
        #expect(changes.staged.first?.hunks?.first?.lines.filter { $0.kind == .addition }.map(\.text) == ["three"])
        #expect(changes.staged.last?.status == .renamed && changes.staged.last?.previousPath == "old.txt")
        #expect(changes.unstaged.map(\.path) == ["a.txt", "b.txt", "logo.bin"])
        #expect(changes.unstaged.first.map { ($0.additions, $0.deletions) } ?? (0, 0) == (1, 1))
        #expect(changes.unstaged.last?.isBinary == true && changes.unstaged.last?.hunks == nil)
        let untracked = Dictionary(uniqueKeysWithValues: changes.untracked.map { ($0.path, $0) })
        #expect(untracked["with space.md"]?.hunks?.first?.lines.map(\.text) == ["# Notes", "first"])
        #expect(untracked["with space.md"]?.additions == 2)
        #expect(untracked["dir/"]?.hunks == [])
        #expect(untracked["image.png"]?.isBinary == true && untracked["image.png"]?.hunks == nil)
        #expect(untracked["big.log"]?.isBinary == false && untracked["big.log"]?.hunks == nil)
        #expect(!changes.isPatchTooLarge)
    }

    /// M7 step 4: while another process holds `index.lock`, the status and both diffs still read and leave the lock as
    /// it was. Without the lock they don't rewrite a stale index either, though porcelain `git diff` refreshes and writes
    /// it when it meets a file whose time changed but not its content, and a plain `git status` does too.
    @Test func readsWithoutTouchingTheIndexOrItsLock() async throws {
        let repo = try Fixture()
        try repo.write(Data("base\n".utf8), to: "base.txt")
        try repo.write(Data("other\n".utf8), to: "other.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "base")
        try repo.write(Data("changed\n".utf8), to: "other.txt")
        try repo.write(Data("new\n".utf8), to: "new.txt")
        try repo.git("add", "new.txt")
        let lock = repo.root.appending(path: ".git/index.lock")
        let index = repo.root.appending(path: ".git/index")
        try Data("held by another process\n".utf8).write(to: lock)
        // The exact time: a date's description has whole seconds only.
        let stamp = { (url: URL) throws -> (TimeInterval?, Data) in
            let date = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
            return (date?.timeIntervalSinceReferenceDate, try Data(contentsOf: url))
        }
        let repository = try await git.inspect(repo.root).repository
        let lockBefore = try stamp(lock)

        let status = try await git.workingStatus(in: repository)
        let changes = try await git.workingChanges(status, in: repository)

        #expect(status.staged == 1 && status.unstaged == 1)
        #expect(changes.staged.map(\.path) == ["new.txt"] && changes.unstaged.map(\.path) == ["other.txt"])
        #expect(try stamp(lock) == lockBefore)

        try FileManager.default.removeItem(at: lock)
        // Same content, another time: the index's record of base.txt is stale, so a refresh would rewrite the index.
        // Seconds back, since git compares whole seconds here.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -10)], ofItemAtPath: repo.root.appending(path: "base.txt").path)
        let indexBefore = try stamp(index)
        let again = try await git.workingChanges(try await git.workingStatus(in: repository), in: repository)
        #expect(again.unstaged.map(\.path) == ["other.txt"])
        #expect(try stamp(index) == indexBefore)
        try repo.git("status", "--porcelain")
        #expect(try stamp(index) != indexBefore, "a plain git status rewrites it, so the check above means something")
    }

    /// A merge stopped by a conflict: the file is listed once, in conflict, with its markers against our side; the
    /// other files keep their diffs, and nothing in conflict counts as staged.
    @Test func aConflictIsOneFileWithItsMarkers() async throws {
        let repo = try Fixture()
        try repo.write(Data("a\nb\n".utf8), to: "f.txt")
        try repo.write(Data("x\n".utf8), to: "g.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "base")
        try repo.git("checkout", "-q", "-b", "side")
        try repo.write(Data("a\nside\n".utf8), to: "f.txt")
        try repo.git("commit", "-q", "-a", "-m", "side")
        try repo.git("checkout", "-q", "main")
        try repo.write(Data("a\nmain\n".utf8), to: "f.txt")
        try repo.write(Data("x\ny\n".utf8), to: "g.txt")
        try repo.git("commit", "-q", "-a", "-m", "main")
        #expect(throws: Fixture.Failure.self) { try repo.git("merge", "-q", "side") }
        try repo.write(Data("x\ny\nz\n".utf8), to: "g.txt")
        let repository = try await git.inspect(repo.root).repository

        let status = try await git.workingStatus(in: repository)
        let changes = try await git.workingChanges(status, in: repository)

        #expect(status.conflicted == 1 && status.unstaged == 1 && status.staged == 0)
        #expect(changes.staged.isEmpty)
        #expect(changes.unstaged.map(\.path) == ["f.txt", "g.txt"])
        #expect(changes.unstaged.first?.status == .unmerged)
        #expect(changes.unstaged.first?.hunks?.first?.lines.contains { $0.kind == .addition && $0.text.hasPrefix("<<<<<<<") } == true)
        #expect(changes.unstaged.last?.hunks?.first?.lines.last?.text == "z")
    }
}
