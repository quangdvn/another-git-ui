import AppKit
@testable import AppState
import GitEngine
import Shell
import SwiftUI
import Synchronization
import Testing
@testable import AppUI

/// BF-22: the graph's "Working changes" row follows the working tree. It's built in a lazy list, where it kept the counts
/// it was first drawn with while the detail beside it was right.
@MainActor
@Suite struct WorkingRowLiveTests {
    static func png(of host: NSHostingView<some View>) async throws -> Data {
        // Settle first: the views behind it load as they appear.
        var last = Data()
        for _ in 0..<30 {
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let data = try #require(rep.representation(using: .png, properties: [:]))
            if data == last {
                return data
            }
            last = data
            try await Task.sleep(for: .milliseconds(150))
        }
        return last
    }

    /// The real sequence that froze the row: a commit moves HEAD and the graph reloads, then the working tree changes.
    @Test func theRowFollowsTheWorkingTreeAfterACommitMovesHead() async throws {
        let id: @Sendable (Int) -> String = { String(format: "%040x", $0) }
        let status = Mutex("1 .M N... 100644 100644 100644 aaa aaa notes.txt\0? draft.md\0? probe.md\0")
        let head = Mutex(2)
        let runner = FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains("--show-toplevel") {
                return .exited(0, stdout: "false\nsha1\n/work/hello/.git\n/work/hello\n")
            }
            if arguments.contains("symbolic-ref") {
                return arguments.last == "HEAD" ? .exited(0, stdout: "main\n") : .exited(1)
            }
            if arguments.contains("--verify") {
                return arguments.last == "HEAD" ? .exited(0, stdout: id(head.withLock { $0 }) + "\n") : .exited(1)
            }
            if arguments.contains("status") {
                return .exited(0, stdout: status.withLock { $0 })
            }
            if arguments.contains("log") {
                let tip = head.withLock { $0 }
                let commits = (tip == 2 ? [(2, 3, "HEAD -> refs/heads/main"), (3, 0, "")] : [(4, 2, "HEAD -> refs/heads/main"), (2, 3, ""), (3, 0, "")]).map { index, parent, refs in
                    [id(index), parent > 0 ? id(parent) : "", "Ada", "ada@example.com", "1700000000", refs, "commit \(index)"].joined(separator: "\0")
                }
                return .exited(0, stdout: commits.map { $0 + "\0" }.joined())
            }
            return .exited(0)
        }
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.appeared()

        let host = NSHostingView(rootView: RepositoryView(store: store).frame(width: 1_000, height: 700).background(Theme.canvas))
        host.appearance = NSAppearance(named: .aqua)
        let window = NSWindow(contentRect: NSRect(x: -4_000, y: -4_000, width: 1_000, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.frame.size = NSSize(width: 1_000, height: 700)
        let initial = try await Self.png(of: host)

        // A commit: HEAD moves on, and what it took is gone from the status.
        head.withLock { $0 = 4 }
        status.withLock { $0 = "? probe.md\0" }
        await store.gitChanged()
        #expect(store.working?.headID == id(4))
        let committed = try await Self.png(of: host)
        try committed.write(to: Snapshot.directory.appending(path: "working-row-live-committed.png"))
        // The commit's own update reaches the row: a graph reload places the row before the status is read again.
        #expect(committed != initial)

        // Then two files turn up.
        status.withLock { $0 = "? a.md\0? b.md\0" }
        await store.workingTreeEdited(WorkingTreeEdits(touchesIndex: true))
        #expect(store.working?.status.untracked == 2)
        let edited = try await Self.png(of: host)
        try edited.write(to: Snapshot.directory.appending(path: "working-row-live-edited.png"))

        #expect(edited != committed)
    }
}
