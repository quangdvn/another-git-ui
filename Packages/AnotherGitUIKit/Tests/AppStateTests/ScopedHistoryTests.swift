import Foundation
import GitEngine
import Shell
import Testing
@testable import AppState

/// A file's history in pages, and its timeline (M8 step 7).
@MainActor
@Suite struct ScopedHistoryTests {
    /// Runs git in `directory` with a fixed author, date and no user config, as GitEngine's tests' `Fixture` does.
    @discardableResult
    static func git(_ arguments: String..., in directory: URL, date: Int) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Git.defaultPath)
        process.arguments = ["-C", directory.path] + arguments
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment.merge(["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_AUTHOR_NAME": "Ada", "GIT_AUTHOR_EMAIL": "ada@example.com",
                           "GIT_COMMITTER_NAME": "Ada", "GIT_COMMITTER_EMAIL": "ada@example.com",
                           "GIT_AUTHOR_DATE": "\(date) +0000", "GIT_COMMITTER_DATE": "\(date) +0000"]) { $1 }
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "git \(arguments.joined(separator: " "))")
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `b.txt`'s five commits, `a.txt` before the third renamed it, each after an unrelated commit; newest first.
    static func renamedFile(in directory: URL) throws -> [String] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try git("init", "-q", "-b", "main", in: directory, date: 0)
        var file = "a.txt"
        var ids: [String] = []
        for step in 1...5 {
            let date = 1_700_000_000 + step * 100
            try Data("\(step)\n".utf8).write(to: directory.appending(path: "other.txt"))
            try git("add", "-A", in: directory, date: date)
            try git("commit", "-q", "-m", "other \(step)", in: directory, date: date)
            if step == 3 {
                try git("mv", "a.txt", "b.txt", in: directory, date: date + 50)
                file = "b.txt"
            }
            try Data((1...step).map { "line \($0)\n" }.joined().utf8).write(to: directory.appending(path: file))
            try git("add", "-A", in: directory, date: date + 50)
            try git("commit", "-q", "-m", "change \(step)", in: directory, date: date + 50)
            ids.insert(try git("rev-parse", "HEAD", in: directory, date: date), at: 0)
        }
        // The newest commit is an unrelated one, so the walk starts with a commit the file's history leaves out.
        try Data("6\n".utf8).write(to: directory.appending(path: "other.txt"))
        try git("commit", "-q", "-am", "other 6", in: directory, date: 1_700_001_000)
        return ids
    }

    /// `--skip` counts every commit `--follow` walks and skips renames among them, so it can't page a file's history:
    /// pages repeated commits, then stopped at the rename (review). Each page reads again from the start, and a
    /// commit the timeline chose is read up to at once.
    @Test func aFilesHistoryPagesAcrossARenameAndRevealsACommit() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "agui-scoped-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let ids = try Self.renamedFile(in: directory)
        let git = Git(runner: SubprocessRunner())
        let repository = try await git.inspect(directory).repository

        let paged = ScopedHistoryStore(scope: .file(path: "b.txt", revision: "HEAD"), repository: repository, git: git, pageSize: 2)
        await paged.load()
        await paged.loadMore()
        await paged.loadMore()
        #expect(paged.fileRevisions.map(\.id) == ids)
        #expect(!paged.hasMore)

        let revealed = ScopedHistoryStore(scope: .file(path: "b.txt", revision: "HEAD"), repository: repository, git: git, pageSize: 2)
        await revealed.load()
        await revealed.loadTimeline()
        #expect(revealed.timeline?.map(\.id) == ids)
        await revealed.reveal(ids[4])
        #expect(revealed.fileRevisions.map(\.id) == ids)
    }

    /// The timeline's failure is its own: the list it was opened from stays (review).
    @Test func aTimelineThatCantBeReadLeavesTheList() async {
        let runner = FakeCommandRunner { command in
            if command.arguments.contains("rev-parse") {
                return .exited(0, stdout: String(repeating: "a", count: 40) + "\n")
            }
            return command.arguments.contains("--numstat") ? .exited(128, stderr: "fatal: too slow\n") : .exited(0)
        }
        let store = ScopedHistoryStore(scope: .file(path: "b.txt", revision: "HEAD"), repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.load()
        await store.loadTimeline()
        #expect(store.error == nil)
        #expect(store.timelineError != nil)
        #expect(store.timeline == nil)
    }
}
