import AppKit
import AppState
import GHAuth
import GitHubAPI
import SwiftUI
import Testing
@testable import AppUI

@MainActor
@Suite struct InboxSnapshotTests {
    enum Fixture: String, CaseIterable, Sendable {
        case populated, empty, error
    }

    @Test(arguments: Fixture.allCases)
    func rendersInLightAndDark(_ fixture: Fixture) throws {
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = InboxSnapshot(fixture: fixture)
                .frame(width: 860)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "inbox-\(fixture.rawValue)-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// BF-14: "Updated … ago" is formatted against the current date as it passes, not once when the screen appears.
    @Test func updatedFollowsTheCurrentDate() {
        let fetchedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let updated = InboxHeader.updated(fetchedAt).locale(Locale(identifier: "en_US"))
        #expect(updated.format(fetchedAt.addingTimeInterval(2 * 60)) == "2 minutes ago")
        #expect(updated.format(fetchedAt.addingTimeInterval(3 * 3_600)) == "3 hours ago")
    }
}

/// The inbox page's parts stacked without the List, which ImageRenderer can't draw.
private struct InboxSnapshot: View {
    let fixture: InboxSnapshotTests.Fixture

    var body: some View {
        let content = Inbox.Section(totalCount: fixture == .populated ? 64 : 0, pullRequests: fixture == .populated ? Self.pullRequests : [])
        VStack(alignment: .leading, spacing: 12) {
            InboxHeader(section: .reviewRequested, content: content, fetchedAt: Date().addingTimeInterval(-120), isRefreshing: false)
            if fixture == .populated {
                AgentsFilterChip(summary: AgentsSummary(content.pullRequests), isOn: .constant(false))
            }
            if fixture == .error {
                BannerView(banner: .signInAgain(AccountID(host: "github.com", login: "octo-one")))
                BannerView(banner: .partialResults(organizations: 2))
            }
            if content.pullRequests.isEmpty {
                EmptyInbox(section: .reviewRequested)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
            } else {
                ForEach(content.pullRequests) { pullRequest in
                    PullRequestRow(pullRequest: pullRequest)
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
            }
        }
        .padding(28)
    }

    static let pullRequests: [PullRequestSummary] = [
        row(1, "Add a commit graph with lane layout", "octo-org/app", "octo-one", .reviewRequired, .success, hoursAgo: 1),
        row(2, "Fix token refresh after a 401 from GitHub", "octo-org/api", "octo-two", .changesRequested, .failure, hoursAgo: 5),
        row(3, "Use Liquid Glass for the sidebar and toolbar", "octo-org/app", "octo-three", .approved, .pending, hoursAgo: 26),
        row(4, "Draft: blame heatmap", "octo-org/history", nil, nil, nil, hoursAgo: 72, draft: true),
        row(5, "Cache the parsed workflow files", "octo-org/app", "copilot-swe-agent", .reviewRequired, .success, hoursAgo: 30, bot: true),
        row(6, "Bump swift-subprocess from 0.1.0 to 0.2.0", "octo-org/app", "dependabot", nil, .success, hoursAgo: 50, bot: true),
    ]

    static func row(
        _ number: Int, _ title: String, _ repository: String, _ author: String?,
        _ decision: PullRequestSummary.ReviewDecision?, _ checks: PullRequestSummary.CheckState?,
        hoursAgo: Double, draft: Bool = false, bot: Bool = false
    ) -> PullRequestSummary {
        PullRequestSummary(
            id: "PR_\(number)", number: 100 + number, title: title, url: URL(string: "https://github.com/\(repository)/pull/\(number)")!,
            isDraft: draft, updatedAt: Date().addingTimeInterval(-hoursAgo * 3600), repository: repository, author: author,
            authorAvatarURL: nil, reviewDecision: decision, checkState: checks, additions: 12 * number, deletions: 3 * number, commentCount: number,
            createdAt: Date().addingTimeInterval(-hoursAgo * 3600), authorIsBot: bot
        )
    }
}
