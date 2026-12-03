import AppKit
import AppState
import Diff
import GitEngine
import GitHubAPI
import Highlight
import Shell
import SwiftUI
import Testing
@testable import AppUI

/// Opt-in: `AGUI_GIT_PERF_REPO=<a large clone> swift test --package-path Packages/AnotherGitUIKit --filter ScrollPerformanceTests`.
/// Scrolls the commit graph's rows and a highlighted diff, built as the app builds them, through an offscreen window
/// and times each step: SwiftUI making the rows that come into view, layout and drawing.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] != nil))
struct ScrollPerformanceTests {
    /// With links: the subjects' numbers, commit IDs and URLs linked, as in the app since M7 step 5.
    @Test(arguments: [false, true])
    func theCommitGraphScrollsWithinAFrame(withLinks: Bool) async throws {
        let path = try #require(ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"])
        let git = Git(runner: SubprocessRunner())
        let store = RepositoryStore(repository: try await git.inspect(URL(fileURLWithPath: path)).repository, git: git)
        await store.load()
        for _ in 0..<3 {
            await store.loadMore()
        }
        // A fast scroll moves about two rows a frame (88 pt, ~5,300 pt/s at 60 fps); a jump a whole window.
        var frames: [Double] = []
        let links = withLinks ? AutolinkContext(store: store, linker: store.autolinker, openCommit: { _ in }, openReference: { _ in }) : nil
        for (name, step) in [("two rows", 2 * GraphCell.rowHeight), ("a window", 700.0)] {
            let (steps, offset) = try Self.scroll(store.rows, columns: store.graphColumns, by: step, links: links)
            let sorted = steps.sorted()
            let median = sorted[sorted.count / 2], p95 = sorted[sorted.count * 95 / 100], worst = sorted.last ?? 0
            print("SCROLL by \(name)\(withLinks ? " with links" : ""): rows=\(store.rows.count) columns=\(store.graphColumns) steps=\(steps.count) median=\(String(format: "%.1f", median)) ms p95=\(String(format: "%.1f", p95)) ms max=\(String(format: "%.1f", worst)) ms offset=\(Int(offset))")
            #expect(offset > 0)
            if frames.isEmpty {
                frames = sorted
            }
        }
        #expect(frames[frames.count * 95 / 100] < 16.7)
    }

    /// This repository's M4 changes (about 3,400 lines of Swift, Markdown and YAML in 53 files), highlighted as a
    /// commit's diff is, in the unified layout.
    @Test func aLongHighlightedDiffScrollsWithinAFrame() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
        let output = try await SubprocessRunner().run(Command("/usr/bin/git", ["-C", root, "diff", "--no-color", "--no-ext-diff", "a981a93", "d056056"]))
        let files = output.stdoutText.components(separatedBy: "\ndiff --git ").compactMap { section -> PullRequestFile? in
            guard let path = section.split(separator: "\n").first(where: { $0.hasPrefix("+++ b/") })?.dropFirst(6) else { return nil }
            let hunks = UnifiedDiff.parse(section)
            return PullRequestFile(path: String(path), previousPath: nil, status: "modified", additions: 0, deletions: 0, hunks: hunks)
        }
        var syntax: [String: [Int: [SyntaxToken]]] = [:]
        await highlightDiff(files) { syntax = $0 }
        let items = DiffItem.make(files, layout: .unified, toggled: [])
        let diff = DiffRows(items: items, layout: .unified, toggle: { _ in }, openOnGitHub: nil, syntax: syntax) { _ in
            EmptyView()
        } composer: { _, _ in
            EmptyView()
        }
        let lines = files.reduce(0) { $0 + ($1.hunks ?? []).reduce(0) { $0 + $1.lines.count } }
        for (name, step) in [("three lines", 60.0), ("a window", 700.0)] {
            let (steps, offset) = try Self.scroll(diff, by: step, height: Double(lines) * 20)
            let sorted = steps.sorted()
            print("SCROLL diff by \(name): files=\(files.count) lines=\(lines) highlighted=\(syntax.count) steps=\(steps.count) median=\(String(format: "%.1f", sorted[sorted.count / 2])) ms p95=\(String(format: "%.1f", sorted[sorted.count * 95 / 100])) ms max=\(String(format: "%.1f", sorted.last ?? 0)) ms offset=\(Int(offset))")
            #expect(offset > 0)
            // Measured 2026-12-02: p95 about 16 ms in Release and up to 23 ms in Debug, mostly SwiftUI's text layout.
            if name == "three lines" {
                #expect(sorted[sorted.count * 95 / 100] < 25)
            }
        }
    }

    static func scroll(_ rows: [HistoryRow], columns: Int, by step: Double, links: AutolinkContext? = nil) throws -> (steps: [Double], offset: Double) {
        let list = LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { HistoryRowView(row: $0, columns: columns) }
        }
        .environment(\.autolinks, links)
        return try scroll(list, by: step, height: Double(rows.count) * GraphCell.rowHeight)
    }

    /// Scrolls `content` `step` points at a time through about `height` points; returns each step's time in ms, and how
    /// far it got.
    static func scroll(_ content: some View, by step: Double, height: Double) throws -> (steps: [Double], offset: Double) {
        let list = ScrollView { content }
            .frame(width: 900, height: 700)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: list)
        window.makeKeyAndOrderFront(nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
        let content = try #require(window.contentView)
        let scrollView = try #require(Self.scrollView(in: content))
        var steps: [Double] = []
        for index in 1...max(Int((height - 700) / step) - 1, 1) {
            let started = ContinuousClock.now
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: Double(index) * step))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            content.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            steps.append(Double((ContinuousClock.now - started) / .microseconds(1)) / 1_000)
        }
        return (steps, scrollView.contentView.bounds.minY)
    }

    static func scrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView { return scrollView }
        for subview in view.subviews {
            if let found = scrollView(in: subview) { return found }
        }
        return nil
    }
}
