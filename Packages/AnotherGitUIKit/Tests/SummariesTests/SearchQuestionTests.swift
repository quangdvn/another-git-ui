import Foundation
import Summaries
import Testing

@Suite struct SearchPartsTests {
    @Test func writesTheSearchAsTyped() {
        #expect(SearchParts(words: ["login", "page"], author: "Ada Lovelace", file: "src/a b.swift", after: "2026-11-01", change: "retryCount").text
            == #"login page author:"Ada Lovelace" file:"src/a b.swift" after:2026-11-01 change:retryCount"#)
        #expect(SearchParts().text.isEmpty)
    }

    /// A made-up author, path or code goes; so do question words, words repeating another part, and dates that aren't days.
    @Test func keepsOnlyWhatTheQuestionNames() {
        let question = "when did Junio drop the merge_commit_sha field from builtin/log.c last month?"
        let made = SearchParts(words: ["when", "drop", "field", "merge_commit_sha", "A"], author: "Junio", file: "path/to/file", after: "2026-11-01",
                               before: "yesterday", change: "merge_commit_sha")
        #expect(made.keeping(onlyWhatsIn: question) == SearchParts(words: ["drop", "field"], author: "Junio", after: "2026-11-01", change: "merge_commit_sha"))
        #expect(SearchParts(author: "A", file: "builtin/log.c").keeping(onlyWhatsIn: question) == SearchParts(file: "builtin/log.c"))
        // Without a time in the question, dates are made up; out of order, the end goes.
        #expect(SearchParts(words: ["bloom"], author: "Junio", after: "2026-01-01", before: "2026-12-01").keeping(onlyWhatsIn: "commits by Junio about bloom filters")
            == SearchParts(words: ["bloom"], author: "Junio"))
        #expect(SearchParts(after: "2026-11-03", before: "2026-11-01").keeping(onlyWhatsIn: "builtin/log.c last month") == SearchParts(after: "2026-11-03"))
        #expect(SearchParts(after: "2024-01-01").keeping(onlyWhatsIn: "fixes since 2024") == SearchParts(after: "2024-01-01"))
        // A verb isn't code; a quoted phrase can be.
        #expect(SearchParts(change: "drop").keeping(onlyWhatsIn: "when did we drop it") == SearchParts())
        #expect(SearchParts(change: "TODO later").keeping(onlyWhatsIn: #"who removed "TODO later""#) == SearchParts(change: "TODO later"))
    }

    /// What the model left out but the question shows by its form.
    @Test func completesPathsAndCodeFromTheQuestion() {
        #expect(SearchParts(words: ["log"]).completing(from: "what changed in builtin/log.c last month?")
            == SearchParts(file: "builtin/log.c"))
        #expect(SearchParts(words: ["merge_commit_sha"]).completing(from: "when did we drop the merge_commit_sha field")
            == SearchParts(change: "merge_commit_sha"))
        #expect(SearchParts().completing(from: "which commit added `retryCount` to README.md") == SearchParts(file: "README.md", change: "retryCount"))
        // Versions, names and URLs aren't paths or code.
        #expect(SearchParts(words: ["GitHub"]).completing(from: "GitHub login fixes since v0.5.0 from https://example.com/x")
            == SearchParts(words: ["GitHub"]))
        #expect(SearchParts(file: "a.swift", change: "x_y").completing(from: "b.swift z_w") == SearchParts(file: "a.swift", change: "x_y"))
    }
}
