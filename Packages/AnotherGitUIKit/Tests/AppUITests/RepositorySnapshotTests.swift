import AppKit
import AppState
import Diff
import GitEngine
import GitHubAPI
import Highlight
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

    @Test func commitDetailRendersInLightAndDark() async throws {
        let commit = Self.commits[2]
        let hunks = UnifiedDiff.parse("""
        @@ -1,5 +1,7 @@
         public struct GraphLayout: Sendable {
        -    private var lanes: [String] = []
        +    /// Lanes from this one on share the overflow column.
        +    public let maxLanes: Int
        +    private var lanes: [String?] = []

             public init() {}
         }
        """)
        let detail = CommitDetail(
            body: "Each lane remembers the commit it expects next, so a branch rejoins where it forked.",
            committerName: "GitHub", committerEmail: "noreply@github.com", committerDate: Date().addingTimeInterval(-9_000),
            files: [ChangedFile(path: "Sources/GitEngine/GraphLayout.swift", status: .modified, hunks: hunks), ChangedFile(path: "Assets/graph.png", status: .added)]
        )
        let files = detail.files.map(PullRequestFile.init(changed:))
        let items = DiffItem.make(files, layout: .unified, toggled: [])
        let syntax = [files[0].path: await SyntaxHighlighter.shared.highlight(hunks, as: .swift)]
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                CommitHeader(commit: commit, detail: detail, openOnGitHub: nil)
                    .padding(20)
                ChangesBar(files: files, layout: .constant(.unified))
                Rectangle().fill(Theme.border).frame(height: 1)
                DiffRows(items: items, layout: .unified, toggle: { _ in }, openOnGitHub: nil, syntax: syntax) { _ in
                    EmptyView()
                } composer: { _, _ in
                    EmptyView()
                }
            }
            .frame(width: 760, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "commit-detail-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func scopedHistoryRendersInLightAndDark() throws {
        let renamed = ChangedFile(path: "Sources/GitEngine/GraphLayout.swift", previousPath: "Sources/GitEngine/Lanes.swift", status: .renamed)
        let revisions = [
            (Self.commits[2], ChangedFile(path: renamed.path, status: .modified)),
            (Self.commits[4], renamed),
            (Self.commits[7], ChangedFile(path: "Sources/GitEngine/Lanes.swift", status: .added)),
        ]
        let hunks = UnifiedDiff.parse("""
        @@ -12,2 +12,2 @@ public struct GraphLayout: Sendable {
        -    public static let defaultMaxLanes = 8
        +    public static let defaultMaxLanes = 12
        """)
        let file = PullRequestFile(path: renamed.path, previousPath: nil, status: "modified", additions: 1, deletions: 1, hunks: hunks)
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(revisions, id: \.0.id) { commit, change in
                        ScopedRow(commit: commit, note: ScopedHistoryView.note(change), isSelected: commit.id == revisions[0].0.id) {}
                    }
                }
                .padding(.vertical, 8)
                Rectangle().fill(Theme.border).frame(height: 1)
                CommitHeader(commit: Self.commits[2], detail: nil, openOnGitHub: nil)
                    .padding(20)
                DiffRows(items: DiffItem.make([file], layout: .unified, toggled: []), layout: .unified, toggle: { _ in }, openOnGitHub: nil) { _ in
                    EmptyView()
                } composer: { _, _ in
                    EmptyView()
                }
            }
            .frame(width: 720, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "scoped-history-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func blameRendersInLightAndDark() async throws {
        func commit(_ id: String, _ summary: String, _ author: String, daysAgo: Double) -> BlameCommit {
            let date = Date().addingTimeInterval(-daysAgo * 86_400)
            return BlameCommit(id: String(repeating: id, count: 32), authorName: author, authorEmail: "", authorDate: date, committerDate: date, summary: summary)
        }
        let old = commit("0a", "chore: initial commit", "Ada", daysAgo: 400)
        let lanes = commit("c3", "feat: assign lanes in topological order", "Linus", daysAgo: 30)
        let limit = commit("d4", "fix: fold lanes past the limit", "Grace", daysAgo: 1)
        let lines = [
            "public struct GraphLayout: Sendable {",
            "    public let maxLanes: Int",
            "    private var lanes: [String?] = []",
            "",
            "    public static let defaultMaxLanes = 12",
            "}",
        ]
        let owners = [old, lanes, lanes, old, limit, old]
        let ages = Git.ageLevels([old, lanes, limit])
        let pullRequests = [
            lanes.id: CommitPullRequest(number: 15, title: "feat: commit graph with lanes", url: URL(string: "https://github.com/octo/app/pull/15")!, state: "MERGED"),
            limit.id: CommitPullRequest(number: 16, title: "fix: fold lanes", url: URL(string: "https://github.com/octo/app/pull/16")!, state: "MERGED"),
        ]
        let tokens = await SyntaxHighlighter.shared.highlight(lines.joined(separator: "\n"), as: .swift)
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    AgeLegend()
                }
                .padding(12)
                ForEach(lines.indices, id: \.self) { index in
                    BlameLineRow(
                        number: index + 1, text: lines[index], tokens: tokens[index],
                        owner: BlameRun(commit: owners[index], lines: (index + 1)..<(index + 2), path: index == 0 ? "Lanes.swift" : "GraphLayout.swift"),
                        startsBlock: index == 0 || owners[index].id != owners[index - 1].id,
                        age: ages[owners[index].id], pullRequest: pullRequests[owners[index].id], currentPath: "GraphLayout.swift"
                    ) { _ in }
                }
            }
            .padding(.bottom, 8)
            .frame(width: 900, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "blame-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func compareRendersInLightAndDark() throws {
        let hunks = UnifiedDiff.parse("""
        @@ -0,0 +1,3 @@
        +struct CompareView: View {
        +    let store: CompareStore
        +}
        """)
        let comparison = Comparison(
            ahead: 2, behind: 1, aheadCommits: [Self.commits[2], Self.commits[4]], behindCommits: [Self.commits[0]],
            files: [ChangedFile(path: "Sources/AppUI/CompareView.swift", status: .added, hunks: hunks)]
        )
        let files = comparison.files.map(PullRequestFile.init(changed:))
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                CompareSummary(comparison: comparison, base: Ref(kind: .remoteBranch, name: "origin/main"), head: Ref(kind: .branch, name: "feat/compare", isHead: true), tab: .constant(.ahead))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                Rectangle().fill(Theme.border).frame(height: 1)
                ForEach(comparison.aheadCommits) { commit in
                    ScopedRow(commit: commit, note: nil, isSelected: commit.id == comparison.aheadCommits.first?.id) {}
                }
                Rectangle().fill(Theme.border).frame(height: 1)
                DiffRows(items: DiffItem.make(files, layout: .unified, toggled: []), layout: .unified, toggle: { _ in }, openOnGitHub: nil) { _ in
                    EmptyView()
                } composer: { _, _ in
                    EmptyView()
                }
            }
            .frame(width: 760, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "compare-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
