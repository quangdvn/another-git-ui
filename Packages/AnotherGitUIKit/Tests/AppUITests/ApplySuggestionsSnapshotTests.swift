import AppKit
@testable import AppState
@testable import GitHubAPI
import SwiftUI
import Testing
@testable import AppUI

/// M9 step 5, part two: choosing review suggestions to commit, one that overlaps a chosen one held back.
@MainActor
@Suite struct ApplySuggestionsSnapshotTests {
    static let suggestions = [
        ReviewSuggestion(id: "C_1", threadID: "T_1", path: "Sources/GitEngine/GraphLayout.swift", lines: 42...42,
                         replacement: ["        guard index + 1 < lanes.count else { return nil }"], author: "copilot-pull-request-reviewer",
                         copilotSeverity: .high, canResolveThread: true),
        ReviewSuggestion(id: "C_2", threadID: "T_2", path: "Sources/GitEngine/GraphLayout.swift", lines: 41...43,
                         replacement: ["        lanes.indices.contains(index + 1) ? lanes[index + 1] : nil"], author: "octo-three",
                         copilotSeverity: nil, canResolveThread: true),
        ReviewSuggestion(id: "C_3", threadID: "T_3", path: "Sources/AppUI/CommitGraphView.swift", lines: 7...8,
                         replacement: [], author: "octo-two", copilotSeverity: nil, canResolveThread: true),
        // Longer than the old six-line preview: every line it commits shows.
        ReviewSuggestion(id: "C_4", threadID: "T_4", path: "Sources/AppUI/Theme.swift", lines: 20...21,
                         replacement: (1...8).map { "    static let step\($0) = \($0 * 4)" }, author: "octo-two", copilotSeverity: nil, canResolveThread: true),
    ]

    @Test func selectAllLeavesOverlappingSuggestionsToTheReviewer() {
        #expect(ApplySuggestionsSheet.selectAll(Self.suggestions) == ["C_3", "C_4"], "C_1 and C_2 change the same line")
    }

    @Test func rendersInLightAndDark() async throws {
        let client = GitHubClient(host: GitHubHost("github.com")!, transport: FakeHTTPTransport { HTTPURLResponse.reply(200, PullRequestDetailSnapshotTests.detailReply, to: $0) }) { _ in "ghp_FAKE" }
        let store = PullRequestStore(summary: PullRequestDetailSnapshotTests.summary, client: client)
        await store.load()
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let sheet = ApplySuggestionsSheet(store: store, suggestions: Self.suggestions) {}
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(sheet, width: 560, appearance: appearance, name: "apply-suggestions-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
        // A long list scrolls inside the sheet instead of setting the window's minimum height.
        let many = (0..<40).map { ReviewSuggestion(id: "C\($0)", threadID: "T\($0)", path: "f\($0).swift", lines: 1...1, replacement: ["x"], author: "o", copilotSeverity: nil, canResolveThread: true) }
        let tall = NSHostingController(rootView: ApplySuggestionsSheet(store: store, suggestions: many) {})
        #expect(tall.sizeThatFits(in: CGSize(width: 560, height: 100_000)).height < 640)
    }
}
