import AppKit
import AppState
import GitHubAPI
import SwiftUI
import Testing
@testable import AppUI

/// M9 step 1: Up Next's groups, reasons and pins, and its empty state.
@MainActor
@Suite struct UpNextSnapshotTests {
    @Test(arguments: [true, false])
    func rendersInLightAndDark(_ isPopulated: Bool) throws {
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = UpNextSnapshot(upNext: isPopulated ? Self.upNext : .empty)
                .frame(width: 520)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "up-next-\(isPopulated ? "populated" : "empty")-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    static let upNext: UpNext = {
        func pr(_ number: Int, _ title: String, _ author: String, hoursAgo: Double, decision: PullRequestSummary.ReviewDecision? = nil,
                checks: PullRequestSummary.CheckState? = nil, draft: Bool = false) -> PullRequestSummary {
            PullRequestSummary(
                id: "PR_\(number)", number: number, title: title, url: URL(string: "https://github.com/octo-org/app/pull/\(number)")!,
                isDraft: draft, updatedAt: Date().addingTimeInterval(-hoursAgo * 3_600), repository: "octo-org/app", author: author,
                authorAvatarURL: nil, reviewDecision: decision, checkState: checks, additions: 10 * number, deletions: 2 * number, commentCount: 0
            )
        }
        func item(_ pullRequest: PullRequestSummary, _ group: UpNext.Group, _ reasons: [UpNext.Reason], pinned: Bool = false) -> UpNext.Item {
            UpNext.Item(pullRequest: pullRequest, group: group, reasons: reasons, isPinned: pinned)
        }
        return UpNext(sections: [
            .init(group: .pinned, items: [item(pr(41, "Release notes for a range", "octo-one", hoursAgo: 3, checks: .failure), .blocked, [.checksFailing], pinned: true)]),
            .init(group: .readyToMerge, items: [item(pr(42, "Add a commit graph with lane layout", "octo-one", hoursAgo: 1, decision: .approved, checks: .success), .readyToMerge, [.approved, .checksPassed])]),
            .init(group: .blocked, items: [item(pr(43, "Fix token refresh after a 401", "octo-one", hoursAgo: 5, decision: .changesRequested, checks: .failure), .blocked, [.checksFailing, .conflicts(base: "main"), .changesRequested])]),
            .init(group: .needsReview, items: [item(pr(44, "Use Liquid Glass for the toolbar", "octo-two", hoursAgo: 26, decision: .reviewRequired, checks: .pending), .needsReview, [.requested(Date().addingTimeInterval(-2 * 86_400)), .newCommitsSinceReview])]),
            .init(group: .replies, items: [item(pr(45, "Blame heatmap", "octo-three", hoursAgo: 8), .replies, [.mentioned])]),
            .init(group: .waiting, items: [item(pr(46, "Tidy the parser", "octo-one", hoursAgo: 30, decision: .reviewRequired, checks: .pending), .waiting, [.waitingForReview, .checksRunning])]),
            .init(group: .drafts, items: [item(pr(47, "Draft: stacked pull requests", "octo-one", hoursAgo: 72, draft: true), .drafts, [])]),
        ], snoozed: [item(pr(48, "Bump the parser", "octo-one", hoursAgo: 4), .waiting, [])])
    }()
}

/// Up Next's parts stacked without the List, which ImageRenderer can't draw.
private struct UpNextSnapshot: View {
    let upNext: UpNext

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            InboxHeader(title: UpNextView.title, count: upNext.waitingOnViewer, fetchedAt: Date().addingTimeInterval(-120), isRefreshing: false)
            if upNext.sections.isEmpty {
                EmptyUpNext()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
            }
            ForEach(upNext.sections) { section in
                UpNextGroupHeader(title: section.group.title, count: section.items.count)
                ForEach(section.items) { item in
                    PullRequestRow(
                        pullRequest: item.pullRequest,
                        note: UpNextView.note(item),
                        noteColor: UpNextView.color(item.group),
                        isPinned: item.isPinned
                    )
                }
            }
            if !upNext.snoozed.isEmpty {
                UpNextGroupHeader(title: "Snoozed", count: upNext.snoozed.count)
            }
        }
        .padding(28)
    }
}
