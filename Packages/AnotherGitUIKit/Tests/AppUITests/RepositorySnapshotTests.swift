import AppKit
import AppState
import GitEngine
import SwiftUI
import Testing
@testable import AppUI

@MainActor
@Suite struct RepositorySnapshotTests {
    static let info = RepositoryInfo(
        repository: Repository(path: "/Users/octo/Developer/another-git-ui"),
        objectFormat: "sha256",
        head: .branch("main"),
        remotes: [Remote(name: "origin", gitHub: GitHubRepository(host: "github.com", owner: "octo", name: "another-git-ui"))]
    )

    static func commit(_ id: String, _ parents: [String], _ subject: String, _ author: String, hoursAgo: Double, refs: [Ref] = []) -> Commit {
        Commit(id: String(repeating: id, count: 32), parents: parents.map { String(repeating: $0, count: 32) }, authorName: author,
               authorEmail: "\(author.lowercased())@example.com", authorDate: Date().addingTimeInterval(-hoursAgo * 3_600), refs: refs, subject: subject)
    }

    /// main merges a feature branch, an octopus joins two more, and an unmerged branch sits on top.
    static let commits = [
        commit("e1", ["a1"], "wip: graph colors", "Grace", hoursAgo: 0.5, refs: [Ref(kind: .branch, name: "feat/colors")]),
        commit("a1", ["b2", "c3"], "Merge branch 'feat/lanes'", "Ada", hoursAgo: 1, refs: [Ref(kind: .branch, name: "main", isHead: true), Ref(kind: .remoteBranch, name: "origin/main")]),
        commit("c3", ["d4"], "feat: assign lanes in topological order", "Linus", hoursAgo: 3, refs: [Ref(kind: .branch, name: "feat/lanes")]),
        commit("b2", ["d4", "f5", "f6"], "Merge branches 'docs' and 'tests'", "Ada", hoursAgo: 5),
        commit("f6", ["d4"], "test: cover octopus merges", "Grace", hoursAgo: 7),
        commit("f5", ["d4"], "docs: describe the graph", "Linus", hoursAgo: 8),
        commit("d4", ["0a"], "fix: page with --skip", "Ada", hoursAgo: 30, refs: [Ref(kind: .tag, name: "v0.1.0")]),
        commit("0a", [], "chore: initial commit", "Ada", hoursAgo: 200),
    ]

    @Test func rendersInLightAndDark() throws {
        var layout = GraphLayout()
        let rows = zip(Self.commits, layout.add(Self.commits)).map(HistoryRow.init)
        let columns = rows.map(\.graph.width).max() ?? 1
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                RepositoryHeader(repository: Self.info.repository, info: Self.info, isLoading: false)
                    .padding(20)
                Rectangle().fill(Theme.border).frame(height: 1)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { HistoryRowView(row: $0, columns: columns) }
                }
                .padding(.vertical, 8)
            }
            .frame(width: 720, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "repository-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
