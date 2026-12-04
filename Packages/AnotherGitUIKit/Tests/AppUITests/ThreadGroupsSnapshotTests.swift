import AppKit
import AppState
@testable import GitHubAPI
import SwiftUI
import Testing
@testable import AppUI

/// M9 step 5: the overview's review threads by who started them, a bot's settled threads folded.
@MainActor
@Suite struct ThreadGroupsSnapshotTests {
    static func thread(
        _ id: String, path: String, by author: String, body: String, bot: Bool = false, severity: PullRequestDetail.CopilotSeverity? = nil,
        resolved: Bool = false, outdated: Bool = false
    ) -> PullRequestDetail.ReviewThread {
        PullRequestDetail.ReviewThread(
            id: id, path: path, line: outdated ? nil : 42, startLine: nil, side: "RIGHT", isResolved: resolved, isOutdated: outdated,
            viewerCanResolve: true, viewerCanReply: true,
            comments: [.init(id: "\(id)-1", author: author, authorAvatarURL: nil, body: body, bodyHTML: "", createdAt: .now,
                             authorIsBot: bot, isCopilotReview: severity != nil, copilotSeverity: severity)]
        )
    }

    @Test func rendersInLightAndDark() throws {
        var detail = PullRequestDetailSnapshotTests.detail
        detail.threads = [
            Self.thread("T_1", path: "Sources/GitEngine/GraphLayout.swift", by: "octo-three", body: "Could the first parent keep its lane here?"),
            Self.thread("T_2", path: "Sources/GitEngine/GraphLayout.swift", by: "copilot-pull-request-reviewer",
                        body: "The loop reads `lanes[index + 1]` past the end when the last lane closes.", bot: true, severity: .high),
            Self.thread("T_3", path: "Sources/AppUI/CommitGraphView.swift", by: "copilot-pull-request-reviewer",
                        body: "Consider caching the row height.", bot: true, severity: .low),
            Self.thread("T_4", path: "Sources/AppUI/CommitGraphView.swift", by: "copilot-pull-request-reviewer",
                        body: "Unused import.", bot: true, severity: .medium, resolved: true),
            Self.thread("T_5", path: "Package.swift", by: "dependabot", body: "Bumps swift-subprocess.", bot: true, outdated: true),
        ]
        detail.threadCount = detail.threads.count
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = ReviewThreadsCard(detail: detail)
                .padding(20)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 640, appearance: appearance, name: "thread-groups-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
