import Diff
import Foundation
@testable import GitHubAPI
import Testing
@testable import AppUI

@Suite struct DiffThreadPlacementTests {
    static let file = PullRequestFile(path: "a.swift", previousPath: nil, status: "modified", additions: 1, deletions: 1,
                                      hunks: UnifiedDiff.parse("@@ -1,3 +1,3 @@\n one\n-two\n+TWO\n three\n"))

    static func thread(_ id: String, line: Int?, side: String, path: String = "a.swift") -> PullRequestDetail.ReviewThread {
        .init(id: id, path: path, line: line, startLine: nil, side: side, isResolved: false, isOutdated: line == nil,
              viewerCanResolve: true, viewerCanReply: true, comments: [])
    }

    /// The order of lines and threads, e.g. `L1 L2 Tleft L2' …`.
    static func order(_ items: [DiffItem]) -> [String] {
        items.compactMap { item in
            switch item {
            case .line(_, let line): line.text
            case .split(_, let row): "\(row.left?.text ?? "_")|\(row.right?.text ?? "_")"
            case .thread(_, let thread): thread.id
            default: nil
            }
        }
    }

    @Test func threadsFollowTheirLineOnTheirSide() {
        let threads = [
            Self.thread("onNewTWO", line: 2, side: "RIGHT"),
            Self.thread("onOldTwo", line: 2, side: "LEFT"),
            Self.thread("outdated", line: nil, side: "RIGHT"),
            Self.thread("otherFile", line: 1, side: "RIGHT", path: "b.swift"),
        ]
        let unified = DiffItem.make([Self.file], layout: .unified, toggled: [], threads: threads)
        #expect(Self.order(unified) == ["one", "two", "onOldTwo", "TWO", "onNewTWO", "three", "outdated"])

        let split = DiffItem.make([Self.file], layout: .split, toggled: [], threads: threads)
        #expect(Self.order(split) == ["one|one", "two|TWO", "onOldTwo", "onNewTWO", "three|three", "outdated"])
    }

    @Test func theComposerOpensUnderItsLineAfterItsThreads() throws {
        let line = try #require(Self.file.hunks?.first?.lines.first { $0.text == "TWO" })
        let target = try #require(ComposerTarget.unified(path: "a.swift", line: line))
        #expect(target.side == "RIGHT")
        #expect(target.number == 2)
        let items = DiffItem.make([Self.file], layout: .unified, toggled: [], threads: [Self.thread("onNewTWO", line: 2, side: "RIGHT")], composer: target)
        let order = items.compactMap { item -> String? in
            switch item {
            case .line(_, let line): line.text
            case .thread(_, let thread): thread.id
            case .composer: "composer"
            default: nil
            }
        }
        #expect(order == ["one", "two", "TWO", "onNewTWO", "composer", "three"])
    }
}

@Suite struct SpokenDiffLineTests {
    @Test func voiceOverHearsWhatChangedAndWhere() {
        #expect(SpokenDiffLine.label(DiffLine(id: 1, kind: .addition, oldLine: nil, newLine: 13, text: "let x = 1")) == "Added line 13: let x = 1")
        #expect(SpokenDiffLine.label(DiffLine(id: 2, kind: .deletion, oldLine: 12, newLine: nil, text: "let y = 2")) == "Removed line 12: let y = 2")
        #expect(SpokenDiffLine.label(DiffLine(id: 3, kind: .context, oldLine: 4, newLine: 5, text: "  ")) == "Line 5: blank")
    }
}
