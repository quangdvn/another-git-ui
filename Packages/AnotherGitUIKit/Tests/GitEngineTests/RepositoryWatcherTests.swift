import Foundation
@testable import GitEngine
import Shell
import Synchronization
import Testing

@Suite struct RepositoryWatcherTests {
    let git = Git(runner: SubprocessRunner())

    final class Signals: Sendable {
        let count = Mutex(0)
        var value: Int { count.withLock { $0 } }
    }

    final class Received: Sendable {
        let edits = Mutex<[WorkingTreeEdits]>([])
        var isEmpty: Bool { edits.withLock(\.isEmpty) }

        /// Everything received since the last call, as one.
        func take() -> WorkingTreeEdits? {
            edits.withLock { edits in
                defer { edits.removeAll() }
                return edits.reduce(nil) { merged, next in merged?.merged(with: next) ?? next }
            }
        }
    }

    static func until(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<50 where !condition() {
            try await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    /// BF-11: a commit, a new branch, a switch and a worktree added in a terminal are reported; staging isn't.
    @Test func reportsWhatChangesTheViewAndNotStaging() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        let directories = try await git.gitDirectories(of: try await git.inspect(repo.root).repository)
        let signals = Signals()
        let watching = Task {
            for await _ in RepositoryWatcher.changes(in: directories, debounce: .milliseconds(50)) {
                signals.count.withLock { $0 += 1 }
            }
        }
        defer { watching.cancel() }
        // The setup's own writes settle first.
        try await Task.sleep(for: .milliseconds(500))
        var seen = signals.value

        try repo.write(Data("staged\n".utf8), to: "staged.txt")
        try repo.git("add", "staged.txt")
        try await Task.sleep(for: .seconds(1))
        #expect(signals.value == seen, "staging was reported")

        let worktree = repo.root.deletingLastPathComponent().appending(path: "worktree").path
        let steps: [(String, () throws -> Void)] = [
            ("a commit", { try repo.git("commit", "-q", "-m", "staged", date: 1_700_000_100) }),
            ("a new branch", { try repo.git("branch", "topic") }),
            ("a switch", { try repo.git("switch", "-q", "topic") }),
            ("a worktree", { try repo.git("worktree", "add", "-q", "--detach", worktree) }),
        ]
        for (name, step) in steps {
            try step()
            let reported = try await Self.until { signals.value > seen }
            #expect(reported, "\(name) wasn't reported")
            try await Task.sleep(for: .milliseconds(300))
            seen = signals.value
        }
    }

    @Test(arguments: [
        ("HEAD", true), ("packed-refs", true), ("refs/heads/main", true), ("refs/remotes/origin/main", true),
        ("worktrees/pr-7", true), ("worktrees/pr-7/HEAD", true),
        ("index", false), ("objects/ab/cdef", false), ("logs/HEAD", false), ("FETCH_HEAD", false),
        ("refs/heads/main.lock", false), ("HEAD.lock", false), ("worktrees/pr-7/index", false),
    ])
    func onlyWhatTheViewShowsMatters(path: String, matters: Bool) {
        #expect(RepositoryWatcher.matters(path) == matters)
    }

    /// M7 step 4: edits to the worktree's files and to its staging area are reported with their paths; git's own
    /// writes inside `.git`, such as a new object, aren't.
    @Test func reportsWorktreeEditsAndStagingButNotGitsOwnFiles() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        let gitDirectory = try #require(try await git.gitDirectories(of: try await git.inspect(repo.root).repository).first)
        let received = Received()
        let watching = Task {
            for await edits in RepositoryWatcher.workingTreeEdits(in: repo.root.path, gitDirectory: gitDirectory, debounce: .milliseconds(50)) {
                received.edits.withLock { $0.append(edits) }
            }
        }
        defer { watching.cancel() }
        try await Task.sleep(for: .milliseconds(500))
        _ = received.take()
        let next = { () async throws -> WorkingTreeEdits? in
            _ = try await Self.until { !received.isEmpty }
            try await Task.sleep(for: .milliseconds(200))
            return received.take()
        }

        try repo.write(Data("edited\n".utf8), to: "base.txt")
        #expect(try await next() == WorkingTreeEdits(paths: ["base.txt"]))

        try repo.write(Data("new\n".utf8), to: "notes/new file.txt")
        #expect(try await next()?.paths.contains("notes/new file.txt") == true)

        try repo.git("add", "base.txt")
        #expect(try await next()?.touchesIndex == true)

        try repo.git("hash-object", "-w", "--stdin")
        try repo.write(Data("refs\n".utf8), to: ".git/description")
        try await Task.sleep(for: .seconds(1))
        #expect(received.isEmpty, "git's own files were reported")
    }

    /// A burst that comes while another waits to be read joins it: a slow reader gets one with every path, not a backlog.
    @Test func burstsThatWaitAreMerged() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        let gitDirectory = try #require(try await git.gitDirectories(of: try await git.inspect(repo.root).repository).first)
        let stream = RepositoryWatcher.workingTreeEdits(in: repo.root.path, gitDirectory: gitDirectory, debounce: .milliseconds(50))
        try await Task.sleep(for: .milliseconds(300))
        for name in ["one.txt", "two.txt", "three.txt"] {
            try repo.write(Data("\(name)\n".utf8), to: name)
            try await Task.sleep(for: .milliseconds(300))
        }

        var edits = stream.makeAsyncIterator()
        let first = await edits.next()

        #expect(first?.paths.isSuperset(of: ["one.txt", "two.txt", "three.txt"]) == true)
    }

    @Test func editsMatterWhenTheyTouchWhatTheStatusLists() {
        let status = WorkingStatus(unstaged: 1, untracked: 1, paths: ["a.txt", "dir/"], untrackedPaths: ["dir/"])

        #expect(WorkingTreeEdits(paths: ["a.txt"]).touch(status))
        #expect(WorkingTreeEdits(paths: ["dir/deep/b.txt"]).touch(status))
        #expect(WorkingTreeEdits(touchesIndex: true).touch(status))
        #expect(WorkingTreeEdits(isRescan: true).touch(status))
        #expect(!WorkingTreeEdits(paths: ["build/out.o", "dirt.txt"]).touch(status))
    }

    /// A linked worktree watches its own git directory and the common one, where the refs live.
    @Test func aLinkedWorktreeWatchesTheCommonDirectoryToo() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        let worktree = repo.root.deletingLastPathComponent().appending(path: "linked")
        try repo.git("worktree", "add", "-q", "--detach", worktree.path)

        let directories = try await git.gitDirectories(of: Repository(path: worktree.path))

        #expect(directories == ["\(repo.realPath)/.git/worktrees/linked", "\(repo.realPath)/.git"])
    }
}
