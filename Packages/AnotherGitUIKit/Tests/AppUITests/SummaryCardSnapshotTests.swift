import AppKit
import AppState
import Summaries
import SwiftUI
import Testing
@testable import AppUI

@MainActor
@Suite struct SummaryCardSnapshotTests {
    struct CannedModel: TextModel {
        let contextSize = 8_192
        let name = "Apple Intelligence on this Mac"

        func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String {
            """
            Adds a **⌘K command palette** that finds inbox pull requests, linked repositories and commands as you type.
            - `FuzzyText` scores in-order matches the way fzf does, so word starts and runs rank first.
            - Navigation moves into `AppModel`, so the palette can select a pull request in its section.
            - Recent picks are saved as IDs in `paletteRecents` and come first with no query.
            - Check: focus moves from the sidebar into the search field when the palette opens.
            """
        }
    }

    static let change = Change(kind: .pullRequest, title: "Add a command palette", description: "", files: [])

    @Test func rendersEachStateInLightAndDark() async throws {
        let done = SummaryStore(makeModel: { CannedModel() }) { Self.change }
        await done.explain()
        let failed = SummaryStore(makeModel: { throw SummaryError.unavailable("Turn on Apple Intelligence in System Settings ▸ Apple Intelligence & Siri to write summaries.") }) { Self.change }
        await failed.explain()
        let working = SummaryStore(makeModel: { CannedModel() }) {
            try await Task.sleep(for: .seconds(30))
            return Self.change
        }
        working.start()
        try await Task.sleep(for: .milliseconds(50))
        defer { working.cancel() }

        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(spacing: 16) {
                SummaryCard(store: done)
                SummaryCard(store: working)
                SummaryCard(store: failed)
            }
            .frame(width: 640)
            .padding(24)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "summary-card-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// M8 real run: a long summary over a comparison scrolls in its box. Laid out in the view itself, its lines'
    /// heights at the narrowest width made the window's content 25,420 points tall, off the screen.
    @Test func aSummaryOverAComparisonKeepsTheWindowItsHeight() async throws {
        let done = SummaryStore(makeModel: { CannedModel() }) { Self.change }
        await done.explain()
        let view = VStack(spacing: 0) {
            ComparisonSummary(store: done)
            Color.clear.frame(maxHeight: .infinity)
        }

        #expect(NSHostingController(rootView: view).sizeThatFits(in: .zero).height <= ComparisonSummary.maxHeight)
    }

    @Test func progressSaysHowManyFilesHaveBeenRead() {
        #expect(SummaryCard.describe(SummaryProgress(done: 0, total: 1)) == "Reading the changes…")
        #expect(SummaryCard.describe(SummaryProgress(done: 1, total: 4)) == "Read 1 of 3 files…")
        #expect(SummaryCard.describe(SummaryProgress(done: 3, total: 4)) == "Putting it together…")
    }
}
