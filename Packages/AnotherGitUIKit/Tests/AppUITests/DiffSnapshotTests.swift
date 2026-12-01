import AppKit
import Diff
@testable import GitHubAPI
import Highlight
import SwiftUI
import Testing
@testable import AppUI

@MainActor
@Suite struct DiffSnapshotTests {
    static let files = [
        PullRequestFile(path: "Sources/GitEngine/GraphLayout.swift", previousPath: nil, status: "modified", additions: 4, deletions: 2, hunks: UnifiedDiff.parse("""
        @@ -12,6 +12,8 @@ struct GraphLayout {
             /// Assigns a lane to each commit in topological order.
             func lanes(for commits: [Commit]) -> [Int] {
        -        var active: [String] = []
        -        return commits.map { _ in 0 }
        +        var active: [String?] = []
        +        // The first parent keeps the lane; other parents take free lanes.
        +        return commits.map { lane(for: $0, in: &active) }
        +    }
             }
         }
        """)),
        PullRequestFile(path: "Assets/graph.png", previousPath: nil, status: "added", additions: 0, deletions: 0, hunks: nil),
    ]

    static let threads = [
        PullRequestDetail.ReviewThread(
            id: "T_1", path: "Sources/GitEngine/GraphLayout.swift", line: 15, startLine: nil, side: "RIGHT",
            isResolved: false, isOutdated: false, viewerCanResolve: true, viewerCanReply: true,
            comments: [
                .init(id: "C_1", author: "octo-three", authorAvatarURL: nil, body: "Should **merges** keep the first parent's lane? See `lane(for:in:)`.", bodyHTML: "", createdAt: Date().addingTimeInterval(-7200)),
                .init(id: "C_2", author: "octo-one", authorAvatarURL: nil, body: "Yes, the first parent keeps it.", bodyHTML: "", createdAt: Date().addingTimeInterval(-3600)),
            ]
        ),
    ]

    @Test(arguments: [DiffLayout.unified, .split])
    func rendersInLightAndDark(_ layout: DiffLayout) async throws {
        let items = DiffItem.make(Self.files, layout: layout, toggled: [], threads: Self.threads)
        let file = Self.files[0]
        let syntax = [file.path: await SyntaxHighlighter.shared.highlight(file.hunks ?? [], as: .swift)]
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = DiffRows(items: items, layout: layout, toggle: { _ in }, openOnGitHub: {}, viewed: { _ in true }, syntax: syntax) {
                ReviewThreadView(thread: $0, store: nil)
            } composer: { _, _ in
                EmptyView()
            }
                .frame(width: 900)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "diff-\(layout.rawValue)-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
