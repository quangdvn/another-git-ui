import AppKit
import AppState
import Diff
import GitHubAPI
import SwiftUI
import Testing
@testable import AppUI

/// M9 step 4: files in review order, each with why it's there.
@MainActor
@Suite struct ReviewOrderSnapshotTests {
    static func file(_ path: String, _ patch: String, added: Int, deleted: Int) -> PullRequestFile {
        PullRequestFile(path: path, previousPath: nil, status: "modified", additions: added, deletions: deleted, hunks: UnifiedDiff.parse(patch))
    }

    @Test func rendersReasonsInLightAndDark() throws {
        let files = [
            Self.file("Package.resolved", "@@ -1,2 +1,2 @@\n {\n-  \"version\" : 2\n+  \"version\" : 3", added: 1, deleted: 1),
            Self.file("Tests/AppStateTests/StoreTests.swift", "@@ -1,1 +1,2 @@\n import Testing\n+@Test func loads() {}", added: 1, deleted: 0),
            Self.file("Sources/AppState/Store.swift", "@@ -3,2 +3,4 @@\n final class Store {\n-    var items: [Item] = []\n+    var items: [Item] = []\n+    var isLoading = false\n+    var error: String?", added: 3, deleted: 1),
        ]
        let open = OpenPullRequestPaths(byNumber: [7: ["Sources/AppState/Store.swift"], 8: ["Sources/AppState/Store.swift", "Package.resolved"]])
        let entries = ReviewOrder.make(files, attributes: nil, openPullRequests: open, excluding: 1)
        let reasons = Dictionary(uniqueKeysWithValues: entries.compactMap { entry in entry.reason.map { (entry.file.path, $0) } })
        #expect(entries.map(\.file.path) == ["Sources/AppState/Store.swift", "Tests/AppStateTests/StoreTests.swift", "Package.resolved"])

        let items = DiffItem.make(entries.map(\.file), layout: .unified, toggled: [])
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = DiffRows(items: items, layout: .unified, toggle: { _ in }, openOnGitHub: nil, viewed: { _ in false }, reasons: reasons) { _ in
                EmptyView()
            } composer: { _, _ in
                EmptyView()
            }
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 720, appearance: appearance, name: "review-order-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// M9 step 6: Explain's sentence for each file, under its name.
    @Test func rendersEachFilesSentenceInLightAndDark() throws {
        let files = [
            Self.file("Sources/AppState/Store.swift", "@@ -3,2 +3,4 @@\n final class Store {\n-    var items: [Item] = []\n+    var items: [Item] = []\n+    var isLoading = false", added: 2, deleted: 1),
            Self.file("Tests/AppStateTests/StoreTests.swift", "@@ -1,1 +1,2 @@\n import Testing\n+@Test func loads() {}", added: 1, deleted: 0),
        ]
        let sentences = [
            "Sources/AppState/Store.swift": "`Store` gains an `isLoading` flag that is set while its items are fetched, so a view can show progress.",
            "Tests/AppStateTests/StoreTests.swift": "Checks that `Store` loads its items.",
        ]
        let items = DiffItem.make(files, layout: .unified, toggled: [])
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = DiffRows(items: items, layout: .unified, toggle: { _ in }, openOnGitHub: nil, viewed: { _ in false }, sentences: sentences) { _ in
                EmptyView()
            } composer: { _, _ in
                EmptyView()
            }
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 720, appearance: appearance, name: "file-sentences-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }
}
