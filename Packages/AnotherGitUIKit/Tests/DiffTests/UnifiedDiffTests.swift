import Testing
@testable import Diff

@Suite struct UnifiedDiffTests {
    @Test func numbersAdditionsDeletionsAndContext() throws {
        let hunks = UnifiedDiff.parse("""
        @@ -10,4 +10,5 @@ func layout()
         let a = 1
        -let b = 2
        +let b = 3
        +let c = 4
         return a
        """)
        let hunk = try #require(hunks.first)
        #expect(hunk.section == "func layout()")
        #expect((hunk.oldStart, hunk.oldCount, hunk.newStart, hunk.newCount) == (10, 4, 10, 5))
        #expect(hunk.lines.map(\.kind) == [.context, .deletion, .addition, .addition, .context])
        #expect(hunk.lines.map(\.oldLine) == [10, 11, nil, nil, 12])
        #expect(hunk.lines.map(\.newLine) == [10, nil, 11, 12, 13])
        #expect(hunk.lines[1].text == "let b = 2")
    }

    @Test(arguments: [
        // A file without a final newline: the marker belongs to the line before it.
        ("@@ -1 +1 @@\n-old\n\\ No newline at end of file\n+new\n\\ No newline at end of file", [true, true], ["old", "new"]),
        // CRLF line endings are stripped from the text.
        ("@@ -1,2 +1,2 @@\r\n same\r\n-old\r\n+new\r\n", [false, false, false], ["same", "old", "new"]),
        // Unicode text and counts.
        ("@@ -1 +1 @@\n-Xin chào 👋\n+こんにちは 👋\n", [false, false], ["Xin chào 👋", "こんにちは 👋"]),
        // `git diff` headers before the first hunk are skipped.
        ("diff --git a/x b/x\nindex 1..2 100644\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-a\n+b\n", [false, false], ["a", "b"]),
    ])
    func handlesEdgeCases(patch: String, noNewline: [Bool], texts: [String]) {
        let lines = UnifiedDiff.parse(patch).flatMap(\.lines)
        #expect(lines.map(\.text) == texts)
        #expect(lines.map(\.hasNoNewline) == noNewline)
    }

    @Test func parsesSeveralHunksAndSkipsTheTrailingEmptyLine() {
        let hunks = UnifiedDiff.parse("@@ -1,2 +1,2 @@\n a\n-b\n+c\n@@ -20,1 +20,2 @@ struct X\n x\n+y\n")
        #expect(hunks.count == 2)
        #expect(hunks[1].section == "struct X")
        #expect(hunks[1].lines.map(\.newLine) == [20, 21])
        #expect(Set(hunks.flatMap(\.lines).map(\.id)).count == 5)
        #expect(UnifiedDiff.parse("").isEmpty)
    }

    @Test func pairsDeletionsWithTheAdditionsThatReplaceThem() throws {
        let hunk = try #require(UnifiedDiff.parse("@@ -1,4 +1,3 @@\n a\n-b\n-c\n-d\n+B\n+C\n e\n").first)
        let rows = UnifiedDiff.splitRows(hunk)
        #expect(rows.map { $0.left?.text } == ["a", "b", "c", "d", "e"])
        #expect(rows.map { $0.right?.text } == ["a", "B", "C", nil, "e"])
    }
}
