import AppKit
import AppState
@testable import GitHubAPI
import Observation
import SwiftUI
import Testing
@testable import AppUI

/// The thread a diff shows inline, kept by its ID while the pull request reloads.
@MainActor
@Suite struct ReviewThreadViewTests {
    @Observable final class Holder {
        var thread: PullRequestDetail.ReviewThread
        init(_ thread: PullRequestDetail.ReviewThread) { self.thread = thread }
    }

    struct Host: View {
        let holder: Holder
        var body: some View { ReviewThreadView(thread: holder.thread, store: nil).frame(width: 600) }
    }

    /// From the code review: a resolved thread starts folded, and its view outlives Unresolve, as a diff's rows keep it by
    /// the thread's ID. It must unfold then, as people unresolve a thread to reply; it stayed folded, with no Show.
    @Test func unresolvingAFoldedThreadUnfoldsIt() {
        let comment = PullRequestDetail.Comment(id: "C_1", author: "octo", authorAvatarURL: nil, body: "Rename this?", bodyHTML: "", createdAt: .now)
        let holder = Holder(PullRequestDetail.ReviewThread(
            id: "T_1", path: "a.swift", line: 3, startLine: nil, side: "RIGHT", isResolved: true, isOutdated: false,
            viewerCanResolve: true, viewerCanReply: true, comments: [comment, comment]
        ))
        // In a window, so SwiftUI runs its updates and `onChange` as in the app.
        let controller = NSHostingController(rootView: Host(holder: holder))
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = controller
        window.orderFront(nil)
        let settle = { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3)) }
        settle()
        let folded = controller.sizeThatFits(in: CGSize(width: 600, height: 10_000)).height

        holder.thread.isResolved = false
        settle()
        let unresolved = controller.sizeThatFits(in: CGSize(width: 600, height: 10_000)).height

        #expect(unresolved > folded + 20, "its comments show")
    }
}
