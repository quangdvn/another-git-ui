import AppKit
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
        items.flatMap { item -> [String] in
            switch item {
            case .segment(_, let segment) where segment.layout == .unified: segment.lines.map(\.text)
            case .segment(_, let segment): segment.pairs.map { "\($0.left?.text ?? "_")|\($0.right?.text ?? "_")" }
            case .thread(_, let thread): [thread.id]
            case .composer: ["composer"]
            default: []
            }
        }
    }

    static func segments(_ items: [DiffItem]) -> Int {
        items.filter { if case .segment = $0 { true } else { false } }.count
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
        // A thread ends the selectable run of lines it follows.
        #expect(Self.segments(unified) == 3)
        #expect(Self.segments(DiffItem.make([Self.file], layout: .unified, toggled: [])) == 1)

        let split = DiffItem.make([Self.file], layout: .split, toggled: [], threads: threads)
        #expect(Self.order(split) == ["one|one", "two|TWO", "onOldTwo", "onNewTWO", "three|three", "outdated"])
    }

    @Test func theComposerOpensUnderItsLineAfterItsThreads() throws {
        let line = try #require(Self.file.hunks?.first?.lines.first { $0.text == "TWO" })
        let target = try #require(ComposerTarget.unified(path: "a.swift", line: line))
        #expect(target.side == "RIGHT")
        #expect(target.number == 2)
        let items = DiffItem.make([Self.file], layout: .unified, toggled: [], threads: [Self.thread("onNewTWO", line: 2, side: "RIGHT")], composer: target)
        #expect(Self.order(items) == ["one", "two", "TWO", "onNewTWO", "composer", "three"])
    }
}

@Suite struct SpokenDiffLineTests {
    @Test func voiceOverHearsWhatChangedAndWhere() {
        #expect(SpokenDiffLine.label(DiffLine(id: 1, kind: .addition, oldLine: nil, newLine: 13, text: "let x = 1")) == "Added line 13: let x = 1")
        #expect(SpokenDiffLine.label(DiffLine(id: 2, kind: .deletion, oldLine: 12, newLine: nil, text: "let y = 2")) == "Removed line 12: let y = 2")
        #expect(SpokenDiffLine.label(DiffLine(id: 3, kind: .context, oldLine: 4, newLine: 5, text: "  ")) == "Line 5: blank")
    }
}

/// BF-02: one text per run of lines, so a selection spans lines and a copy holds just the code.
@MainActor
@Suite struct DiffTextViewTests {
    static let hunk = UnifiedDiff.parse("@@ -1,4 +1,4 @@\n one\n-two\n+TWO\n three\n four\n")[0]

    @Test func aSelectionAcrossRowsCopiesOnlyTheirCode() throws {
        let view = DiffSegmentView()
        view.show(path: "a.swift", segment: DiffSegment(layout: .unified, lines: Self.hunk.lines), tokens: [:])
        #expect(view.height(forWidth: 600) > 0)
        let text = try #require(view.textViews.first)
        let three = (text.string as NSString).range(of: "three")
        text.setSelectedRange(NSRange(location: 0, length: three.location))
        let board = NSPasteboard(name: NSPasteboard.Name("agui-test-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        #expect(text.writeSelection(to: board, types: text.writablePasteboardTypes))
        #expect(board.string(forType: .string) == "one\ntwo\nTWO\n")
    }

    @Test func splitHalvesKeepTheirRowsSideBySide() throws {
        let long = String(repeating: "wrapping words ", count: 30)
        let hunk = UnifiedDiff.parse("@@ -1,2 +1,2 @@\n-\(long)\n+short\n same\n")[0]
        let view = DiffSegmentView()
        view.show(path: "a.swift", segment: DiffSegment(layout: .split, pairs: UnifiedDiff.splitRows(hunk)), tokens: [:])
        _ = view.height(forWidth: 500)
        let left = try #require(view.textViews.first)
        let right = try #require(view.textViews.last)
        #expect(left.rowHeights.count == 2)
        // The long line wraps on the left, and the right row grows to match, so "same" lines up.
        #expect(left.rowHeights[0] > left.rowHeights[1] * 2)
        #expect(left.rowHeights == right.rowHeights)
        #expect(left.rect(ofRow: 1).minY == right.rect(ofRow: 1).minY)
    }

    @Test func voiceOverReadsEachLine() throws {
        let view = DiffSegmentView()
        view.show(path: "a.swift", segment: DiffSegment(layout: .unified, lines: Self.hunk.lines), tokens: [:])
        let labels = (view.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityLabel() }
        #expect(labels.contains("Added line 2: TWO"))
        #expect(labels.contains("Removed line 2: two"))
    }

    /// BF-14: a line's VoiceOver actions are its context menu's: Comment only where the line can take one, and the line's
    /// history wherever the menu offers it.
    @Test func voiceOverActionsFollowTheContextMenu() throws {
        let view = DiffSegmentView()
        view.show(path: "a.swift", segment: DiffSegment(layout: .unified, lines: Self.hunk.lines), tokens: [:])
        let first = try #require(view.accessibilityChildren()?.first as? NSAccessibilityElement)
        func actions() -> [String] {
            first.accessibilityCustomActions()?.map(\.name) ?? []
        }
        var requests: [HistoryRequest] = []

        // A commit's diff: nowhere to comment, and each line has a history.
        view.setActions(onComment: nil, onHistory: { requests.append($0) }, offersLineHistory: true)
        #expect(actions() == ["Show History of This Line"])
        #expect(first.accessibilityCustomActions()?.first?.handler?() == true)
        guard case .line(let path, let line) = requests.first else {
            Issue.record("expected the line's history, got \(requests)")
            return
        }
        #expect(path == "a.swift")
        #expect(line.text == "one")
        // A pull request's: comments, and no line history, which GitHub doesn't have.
        view.setActions(onComment: { _ in }, onHistory: { _ in }, offersLineHistory: false)
        #expect(actions() == ["Comment on this line"])
        // A comparison's: neither.
        view.setActions(onComment: nil, onHistory: nil, offersLineHistory: true)
        #expect(actions().isEmpty)
    }

    /// M8: in a checkout's diff, a line the file still has opens in the editor at its new number; a removed line, a
    /// file the checkout no longer has, and a pull request's diff have no editor item.
    @Test func aCheckoutsDiffOpensItsLinesInTheEditor() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "agui-editor-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appending(path: "a.swift"))
        let editor = EditorOpener(root: root.path, editor: Editor(kind: .vsCode, application: URL(fileURLWithPath: "/Applications/Visual Studio Code.app")))
        let view = DiffSegmentView()
        view.show(path: "a.swift", segment: DiffSegment(layout: .unified, lines: Self.hunk.lines), tokens: [:])
        let text = try #require(view.textViews.first)
        let elements = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }

        view.setActions(onComment: nil, onHistory: nil, offersLineHistory: true, editor: editor)
        // one, -two, +TWO, three, four
        #expect((0..<5).map { text.editorLine(row: $0) } == [1, nil, 2, 3, 4])
        #expect(elements.first?.accessibilityCustomActions()?.map(\.name) == ["Open in Visual Studio Code at Line 1"])
        #expect(elements[1].accessibilityCustomActions()?.isEmpty == true)

        view.show(path: "gone.swift", segment: DiffSegment(layout: .unified, lines: Self.hunk.lines), tokens: [:])
        #expect(view.textViews.first?.editorLine(row: 0) == nil)
        view.show(path: "a.swift", segment: DiffSegment(layout: .unified, lines: Self.hunk.lines), tokens: [:])
        view.setActions(onComment: nil, onHistory: nil, offersLineHistory: true, editor: nil)
        #expect(view.textViews.first?.editorLine(row: 0) == nil)
    }
}
