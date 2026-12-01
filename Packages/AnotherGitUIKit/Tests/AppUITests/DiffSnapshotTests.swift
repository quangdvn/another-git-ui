import AppKit
import Diff
@testable import GitHubAPI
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

    @Test(arguments: [DiffLayout.unified, .split])
    func rendersInLightAndDark(_ layout: DiffLayout) throws {
        let items = DiffItem.make(Self.files, layout: layout, toggled: [])
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = DiffRows(items: items, layout: layout, toggle: { _ in }, openOnGitHub: {})
                .frame(width: 900)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "diff-\(layout.rawValue)-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
