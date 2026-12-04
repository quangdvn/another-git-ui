import AppKit
import AppState
import Diff
import GitHubAPI
import SwiftUI
import Testing
@testable import AppUI

/// M9 step 3: the switch between all the changes and those since the viewer's review, with what it can't show.
@MainActor
@Suite struct SinceReviewSnapshotTests {
    nonisolated static let detail = #"""
    {"data":{"repository":{"pullRequest":{"id":"PR_1","number":1,"title":"t","url":"https://github.com/o/r/pull/1","state":"OPEN",
     "isDraft":false,"createdAt":"2026-12-01T00:00:00Z","updatedAt":"2026-12-01T00:00:00Z","author":{"login":"octo","avatarUrl":null},
     "baseRefName":"main","headRefName":"f","headRefOid":"head","mergeable":"MERGEABLE","reviewDecision":null,"viewerDidAuthor":false,"additions":1,"deletions":0,
     "changedFiles":1,"bodyHTML":"","reviewRequests":{"nodes":[]},"latestReviews":{"nodes":[]},
     "viewerLatestReview":{"state":"COMMENTED","submittedAt":"2026-12-02T10:00:00Z","commit":{"oid":"reviewed"}},
     "files":{"totalCount":1,"nodes":[{"path":"a.swift","additions":1,"deletions":0,"changeType":"MODIFIED","viewerViewedState":"VIEWED"}]},
     "reviewThreads":{"totalCount":0,"nodes":[]},"statusCheckRollup":null}}}}
    """#

    /// From the code review: both modes number a file's lines from 0, so a segment of the same file keeps its ID across
    /// a switch, and its view must still draw the new lines.
    @Test func aSegmentWithTheSameIDDrawsItsNewLines() {
        func segment(_ text: String) -> DiffSegment {
            DiffSegment(layout: .unified, lines: [
                DiffLine(id: 0, kind: .context, oldLine: 9, newLine: 9, text: "context"),
                DiffLine(id: 1, kind: .addition, oldLine: nil, newLine: 10, text: text),
            ])
        }
        let view = DiffSegmentView()
        view.show(path: "src/net.c", segment: segment("all changes"), tokens: [:])
        #expect(segment("all changes").id == segment("since my review").id)

        view.show(path: "src/net.c", segment: segment("since my review"), tokens: [:])

        #expect(view.textViews.first?.rows.compactMap { $0?.text } == ["context", "since my review"])
    }

    enum State: String, CaseIterable, Sendable {
        case baseMerged, rewritten
    }

    @Test(arguments: State.allCases)
    func rendersInLightAndDark(_ state: State) async throws {
        let commits = state == .rewritten ? #"[{"sha":"other","parents":[{"sha":"b"}]}]"#
            : #"[{"sha":"reviewed","parents":[{"sha":"b"}]},{"sha":"m","parents":[{"sha":"reviewed"},{"sha":"main"}]},{"sha":"c","parents":[{"sha":"m"}]}]"#
        let transport = FakeHTTPTransport { request in
            let path = request.url?.path ?? ""
            let reply = path.hasSuffix("/graphql") ? Self.detail
                : path.hasSuffix("/commits") ? commits
                : path.contains("/compare/") ? #"{"status":"ahead","ahead_by":3,"files":[{"filename":"a.swift","status":"modified","additions":1,"deletions":0}]}"#
                : #"{"files":[{"filename":"a.swift"}]}"#
            return HTTPURLResponse.reply(200, reply, to: request)
        }
        let summary = PullRequestSummary(
            id: "PR_1", number: 1, title: "t", url: URL(string: "https://github.com/o/r/pull/1")!, isDraft: false, updatedAt: .now,
            repository: "o/r", author: "octo", authorAvatarURL: nil, reviewDecision: nil, checkState: nil, additions: 1, deletions: 0, commentCount: 0
        )
        let store = PullRequestStore(summary: summary, client: GitHubClient(host: GitHubHost("github.com")!, transport: transport) { _ in "gho_TEST" })
        await store.load()
        await store.loadSinceReview()

        // Seen in a real run: a wrapping note measured at the narrowest width made the window's content 1,353 pt tall.
        let bar = NSHostingController(rootView: SinceReviewBar(store: store, showsSinceReview: .constant(true)))
        #expect(bar.sizeThatFits(in: .zero).height < 80, "the note never sets the window's minimum height")

        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = SinceReviewBar(store: store, showsSinceReview: .constant(true))
                .padding(20)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 560, appearance: appearance, name: "since-review-\(state.rawValue)-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
