import AppKit
import AppState
@testable import GitHubAPI
import SwiftUI
import Testing
@testable import AppUI

@MainActor
@Suite struct PullRequestDetailSnapshotTests {
    static let summary = PullRequestSummary(
        id: "PR_1", number: 42, title: "Add a commit graph with lane layout", url: URL(string: "https://github.com/octo-org/app/pull/42")!,
        isDraft: false, updatedAt: Date().addingTimeInterval(-3600), repository: "octo-org/app", author: "octo-one",
        authorAvatarURL: nil, reviewDecision: .changesRequested, checkState: .failure, additions: 120, deletions: 8, commentCount: 3
    )

    static let detail = PullRequestDetail(
        id: "PR_1", number: 42, title: summary.title, url: summary.url, repository: "octo-org/app", state: .open, isDraft: false,
        viewerDidAuthor: false, author: "octo-one", authorAvatarURL: nil, createdAt: Date().addingTimeInterval(-86_400 * 3), updatedAt: Date(),
        baseRef: "main", headRef: "feat/commit-graph-with-lane-layout-and-overflow-column", headOid: String(repeating: "a", count: 64), mergeable: .mergeable,
        mergeStateStatus: "BLOCKED", allowedMergeMethods: [.merge, .squash, .rebase], defaultMergeMethod: .squash,
        autoMergeAllowed: true, autoMergeEnabled: false, viewerCanEnableAutoMerge: true, viewerCanDisableAutoMerge: false,
        viewerCanUpdate: true, viewerPermission: "WRITE", reviewDecision: .changesRequested, additions: 120, deletions: 8, changedFiles: 3, bodyHTML: "",
        requestedReviewers: ["octo-two"],
        latestReviews: [.init(author: "octo-three", state: "CHANGES_REQUESTED", submittedAt: Date())],
        files: [
            .init(path: "Sources/GitEngine/GraphLayout.swift", additions: 100, deletions: 0, changeType: "ADDED", isViewed: true),
            .init(path: "Sources/AppUI/CommitGraphView.swift", additions: 20, deletions: 2, changeType: "MODIFIED", isViewed: false),
            .init(path: "Sources/Old/LegacyGraph.swift", additions: 0, deletions: 6, changeType: "DELETED", isViewed: false),
        ],
        fileCount: 3,
        threads: [
            .init(id: "T_1", path: "Sources/GitEngine/GraphLayout.swift", line: 42, startLine: nil, side: "RIGHT", isResolved: false, isOutdated: false,
                  viewerCanResolve: true, viewerCanReply: true,
                  comments: [.init(id: "C_1", author: "octo-three", authorAvatarURL: nil, body: "Could the first parent keep its lane here?", bodyHTML: "", createdAt: Date()),
                             .init(id: "C_2", author: "octo-one", authorAvatarURL: nil, body: "Done.", bodyHTML: "", createdAt: Date())]),
            .init(id: "T_2", path: "Sources/Old/LegacyGraph.swift", line: nil, startLine: nil, side: "LEFT", isResolved: true, isOutdated: true,
                  viewerCanResolve: true, viewerCanReply: true,
                  comments: [.init(id: "C_3", author: "octo-two", authorAvatarURL: nil, body: "Remove this file?", bodyHTML: "", createdAt: Date())]),
        ],
        threadCount: 2,
        checkState: .failure,
        checks: [
            .init(id: "0", name: "build", outcome: .success, url: URL(string: "https://example.com"), jobID: 1),
            .init(id: "1", name: "test (macos-26)", outcome: .failure, url: URL(string: "https://example.com"), jobID: 2),
            .init(id: "2", name: "lint", outcome: .pending, url: nil, jobID: 3),
        ],
        pendingReviewID: nil,
        pendingCommentCount: 0
    )

    @Test func rendersInLightAndDark() throws {
        let summary = Self.summary
        let detail = Self.detail
        // 760 pt is the usual pane; 420 pt checks that the header reflows instead of breaking words (BF-01).
        for width in [760.0, 420] {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = PullRequestDetailContent(summary: summary, detail: detail, errorMessage: nil, isLoading: false, showsDescription: false)
                    .padding(28)
                    .frame(width: width)
                    .background(Theme.canvas)
                    .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                let name = width == 760 ? "pull-request-\(suffix)" : "pull-request-\(Int(width))-\(suffix)"
                let url = try Snapshot.write(view, appearance: appearance, name: name)
                #expect(FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    /// BF-10: a log with a 60,000-character line wraps at the pane's width and opens at its end, at the left edge.
    @Test func theJobLogWrapsAndOpensAtItsEnd() throws {
        let lines = (1...400).map { "line \($0)" } + [String(repeating: "x", count: 60_000)] + (401...420).map { "line \($0)" }
        let scrollView = JobLogScrollView()
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 720, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = scrollView
        scrollView.show(lines.joined(separator: "\n"))
        window.orderFront(nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))

        let visible = scrollView.contentView.bounds
        let content = scrollView.textView.frame
        #expect(content.width <= scrollView.contentSize.width)
        #expect(visible.minX == 0)
        #expect(content.height > visible.height * 4, "the long line wraps over many lines")
        #expect(visible.maxY >= content.height - 1, "the end of the log is in view")
    }

    /// BF-17: the log keeps its end in view when the text view becomes first responder and when a narrower window wraps
    /// it into more lines; once the user scrolls up, a resize leaves it where it is.
    @Test func theJobLogKeepsItsEndUntilScrolledAway() throws {
        let lines = (1...600).map { "line \($0): " + String(repeating: "word ", count: 30) } + [String(repeating: "x", count: 20_000)]
        let scrollView = JobLogScrollView()
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 720, height: 480), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = scrollView
        scrollView.show(lines.joined(separator: "\n"))
        window.makeKeyAndOrderFront(nil)
        let settle = { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3)) }
        settle()

        window.makeFirstResponder(scrollView.textView)
        settle()
        #expect(scrollView.isAtEnd, "becoming first responder keeps the end in view")

        let height = scrollView.textView.frame.height
        window.setContentSize(NSSize(width: 420, height: 480))
        settle()
        #expect(scrollView.textView.frame.height > height, "the narrower window wraps the log into more lines")
        #expect(scrollView.isAtEnd, "a resize keeps the end in view")

        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 0))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        settle()
        window.setContentSize(NSSize(width: 600, height: 480))
        settle()
        #expect(scrollView.contentView.bounds.minY == 0, "after the user scrolls up, a resize doesn't pull the log back down")
        #expect(!scrollView.keepsEnd)
    }

    /// BF-08: the app's windows show tooltips while another app is in front.
    @Test func windowsShowTooltipsWhileInactive() {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        #expect(!window.allowsToolTipsWhenApplicationIsInactive)
        window.contentView = NSHostingView(rootView: Color.clear.background(ToolTipsWhenInactive()))
        window.orderFront(nil)
        window.displayIfNeeded()
        #expect(window.allowsToolTipsWhenApplicationIsInactive)
    }

    /// BF-05: in the narrowest detail pane, with a repository name that has to truncate, the header's buttons stay inside
    /// the pane instead of widening the content.
    @Test func fitsTheNarrowestDetailPane() {
        var summary = Self.summary
        summary.repository = "octo-organization/a-repository-with-a-rather-long-name"
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: FakeHTTPTransport { _ in throw URLError(.notConnectedToInternet) }) { _ in "ghp_FAKE" }
        let content = PullRequestDetailContent(summary: summary, detail: Self.detail, errorMessage: nil, isLoading: false, showsDescription: false,
                                               store: PullRequestStore(summary: summary, client: client))
        let width = SplitWidths.detail - 2 * 28
        #expect(NSHostingController(rootView: content).sizeThatFits(in: CGSize(width: width, height: 100_000)).width <= width)
    }

    nonisolated static let detailReply = #"""
    {"data":{"repository":{"pullRequest":{"id":"PR_1","number":3335,"title":"Add a commit graph with lane layout","url":"https://github.com/octo-org/app/pull/3335",
     "state":"OPEN","isDraft":false,"createdAt":"2026-12-01T00:00:00Z","updatedAt":"2026-12-01T00:00:00Z","author":{"login":"octo-one","avatarUrl":null},
     "baseRefName":"main","headRefName":"feat/commit-graph","headRefOid":"abc","mergeable":"MERGEABLE","mergeStateStatus":"CLEAN","reviewDecision":"APPROVED",
     "viewerDidAuthor":false,"viewerCanUpdate":true,"viewerCanEnableAutoMerge":true,"viewerCanDisableAutoMerge":false,"viewerCanMergeAsAdmin":false,
     "autoMergeRequest":null,"repository":{"mergeCommitAllowed":true,"squashMergeAllowed":true,"rebaseMergeAllowed":false,"autoMergeAllowed":true,
     "viewerDefaultMergeMethod":"SQUASH","viewerPermission":"WRITE"},"additions":120,"deletions":8,"changedFiles":3,"bodyHTML":"","bodyText":"",
     "reviewRequests":{"nodes":[]},"latestReviews":{"nodes":[]},"files":{"totalCount":0,"nodes":[]},"reviewThreads":{"totalCount":0,"nodes":[]},
     "reviews":{"nodes":[]},"statusCheckRollup":null}},"rateLimit":{"cost":1,"remaining":4999}}}
    """#

    /// BF-14: the merge sheet, whose Cancel is plain so only the confirmation stands out, and the Finish popover, with a
    /// placeholder in its text box and a Cancel, light and dark.
    @Test func mergeSheetAndFinishPopoverRenderInLightAndDark() async throws {
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: FakeHTTPTransport { HTTPURLResponse.reply(200, Self.detailReply, to: $0) }) { _ in "ghp_FAKE" }
        let store = PullRequestStore(summary: Self.summary, client: client)
        await store.load()
        #expect(store.detail?.number == 3335)
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let scheme: ColorScheme = appearance == .darkAqua ? .dark : .light
            let merge = try Snapshot.writeHosted(MergeSheet(store: store) {}.environment(\.colorScheme, scheme), width: 460, appearance: appearance, name: "merge-sheet-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: merge.path))
            let finish = FinishReviewForm(store: store) {}
                .background(Theme.canvas)
                .environment(\.colorScheme, scheme)
            let url = try Snapshot.writeHosted(finish, width: 400, appearance: appearance, name: "finish-review-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
