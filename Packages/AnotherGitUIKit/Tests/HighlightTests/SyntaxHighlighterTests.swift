import Diff
import Testing
@testable import Highlight

@Suite struct SyntaxHighlighterTests {
    struct Sample: Sendable, CustomTestStringConvertible {
        var language: SyntaxLanguage
        var code: String
        /// Fragments and the one kind that must cover each of them; nil means plain text.
        var expected: [(String, SyntaxToken.Kind?)]
        var testDescription: String { language.rawValue }
    }

    /// One snippet per grammar, which also proves that each grammar's query bundle loads and compiles.
    static let samples = [
        Sample(language: .swift, code: #"let name = "Quang" // greet"#, expected: [("let", .keyword), ("Quang", .string), ("// greet", .comment), ("name", nil)]),
        Sample(language: .typescript, code: "const count: number = 42;", expected: [("const", .keyword), ("number", .type), ("42", .number)]),
        Sample(language: .tsx, code: #"const view = <Card title="Hi" />;"#, expected: [("const", .keyword), ("Card", .type), (#""Hi""#, .string)]),
        Sample(language: .javascript, code: #"function greet() { return "hi"; }"#, expected: [("function", .keyword), ("greet", .function), ("return", .keyword), (#""hi""#, .string)]),
        Sample(language: .python, code: "def greet():  # say hi\n    return True", expected: [("def", .keyword), ("greet", .function), ("# say hi", .comment), ("True", .number)]),
        Sample(language: .go, code: #"func main() { fmt.Println("hi") }"#, expected: [("func", .keyword), ("main", .function), (#""hi""#, .string)]),
        Sample(language: .java, code: "@Override public String name() { return \"Quang\"; } // greet", expected: [("Override", .keyword), ("public", .keyword), ("String", .type), ("name", .function), (#""Quang""#, .string), ("// greet", .comment)]),
        // A key is a string node too; the more specific `@string.special.key` capture keeps it plain.
        Sample(language: .json, code: #"{"name": "Quang", "stars": 5}"#, expected: [(#""name""#, nil), (#""Quang""#, .string), ("5", .number)]),
        Sample(language: .yaml, code: "name: Quang # owner\nstars: 5", expected: [("name", nil), ("Quang", .string), ("# owner", .comment), ("5", .number)]),
        Sample(language: .markdown, code: "# Title\n\n[home]: https://example.com", expected: [("#", .punctuation), ("Title", .keyword), ("https://example.com", .function)]),
    ]

    @Test(arguments: samples)
    func highlightsEachLanguage(_ sample: Sample) async {
        let lines = await SyntaxHighlighter().highlight(sample.code, as: sample.language)
        let texts = sample.code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.count == texts.count)
        for (fragment, kind) in sample.expected {
            let found = zip(texts, lines).lazy.compactMap { Self.kinds(of: fragment, in: $0, tokens: $1) }.first
            #expect(found == [kind], "\(fragment)")
        }
    }

    @Test func diffLinesTakeTheirTokensFromTheirOwnSide() async throws {
        let hunks = UnifiedDiff.parse("""
        @@ -1,3 +1,3 @@
         /* A comment that
        -   ends here */ let old = 1
        +   ends here */ var new = "two"
         let tail = 3
        """)
        let lines = try #require(hunks.first?.lines)
        let tokens = await SyntaxHighlighter().highlight(hunks, as: .swift)
        func kinds(_ fragment: String, at index: Int) -> Set<SyntaxToken.Kind?>? {
            Self.kinds(of: fragment, in: lines[index].text, tokens: tokens[lines[index].id] ?? [])
        }
        // The block comment runs across lines, on both sides.
        #expect(kinds("A comment that", at: 0) == [.comment])
        #expect(kinds("ends here */", at: 1) == [.comment])
        #expect(kinds("ends here */", at: 2) == [.comment])
        // The deleted line is parsed with the old side, the added one with the new side.
        #expect(kinds("let", at: 1) == [.keyword])
        #expect(kinds("1", at: 1) == [.number])
        #expect(kinds("var", at: 2) == [.keyword])
        #expect(kinds("two", at: 2) == [.string])
        #expect(kinds("3", at: 3) == [.number])
    }

    /// The kinds over each UTF-16 unit of `fragment` (nil for plain text), or nil when the line doesn't contain it.
    static func kinds(of fragment: String, in line: String, tokens: [SyntaxToken]) -> Set<SyntaxToken.Kind?>? {
        guard let range = line.range(of: fragment) else { return nil }
        let start = line.utf16.distance(from: line.utf16.startIndex, to: range.lowerBound)
        return Set((start..<start + fragment.utf16.count).map { offset in tokens.first { $0.range.contains(offset) }?.kind })
    }
}
