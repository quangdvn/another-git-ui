import AppKit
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

    static let commits = [
        Commit(id: String(repeating: "a1", count: 32), parents: ["b2"], authorName: "Ada", authorEmail: "ada@example.com", authorDate: Date().addingTimeInterval(-1_800),
               refs: [Ref(kind: .branch, name: "main", isHead: true), Ref(kind: .remoteBranch, name: "origin/main")], subject: "feat: commit graph lanes"),
        Commit(id: String(repeating: "b2", count: 32), parents: ["c3", "d4"], authorName: "Grace", authorEmail: "grace@example.com", authorDate: Date().addingTimeInterval(-86_400),
               refs: [Ref(kind: .tag, name: "v0.1.0")], subject: "Merge pull request #12 from octo/feat/checks-merge"),
        Commit(id: String(repeating: "c3", count: 32), parents: [], authorName: "Linus", authorEmail: "linus@example.com", authorDate: Date().addingTimeInterval(-86_400 * 9),
               refs: [Ref(kind: .branch, name: "feat/graph")], subject: "chore: initial commit"),
    ]

    @Test func rendersInLightAndDark() throws {
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                RepositoryHeader(repository: Self.info.repository, info: Self.info, isLoading: false)
                    .padding(20)
                Rectangle().fill(Theme.border).frame(height: 1)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Self.commits) { CommitRow(commit: $0) }
                }
                .padding(20)
            }
            .frame(width: 640, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "repository-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
