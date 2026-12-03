import Diff
import Foundation
import os
import SwiftTreeSitter
import TreeSitterGo
import TreeSitterJava
import TreeSitterJavaScript
import TreeSitterJSON
import TreeSitterMarkdown
import TreeSitterPython
import TreeSitterSwift
import TreeSitterTSX
import TreeSitterTypeScript
import TreeSitterYAML

private let log = Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "Highlight")

/// A run of one kind of token within a line, in UTF-16 offsets from the start of the line.
public struct SyntaxToken: Sendable, Equatable {
    public enum Kind: Int8, Sendable, CaseIterable {
        case keyword, string, comment, number, type, function, punctuation
    }

    public var kind: Kind
    public var range: Range<Int>

    public init(kind: Kind, range: Range<Int>) {
        self.kind = kind
        self.range = range
    }
}

/// The languages with a bundled tree-sitter grammar. Other files stay plain text.
public enum SyntaxLanguage: String, Sendable, CaseIterable {
    case swift, typescript, tsx, javascript, python, go, java, json, yaml, markdown

    public init?(path: String) {
        switch (path as NSString).pathExtension.lowercased() {
        case "swift": self = .swift
        case "ts", "mts", "cts": self = .typescript
        case "tsx": self = .tsx
        case "js", "mjs", "cjs", "jsx": self = .javascript
        case "py", "pyi": self = .python
        case "go": self = .go
        case "java": self = .java
        case "json": self = .json
        case "yml", "yaml": self = .yaml
        case "md", "markdown": self = .markdown
        default: return nil
        }
    }

    /// The parser, and its highlight queries in the order the grammar's `tree-sitter.json` lists them.
    fileprivate var grammar: (language: OpaquePointer, queries: [(bundle: String, file: String)]) {
        let javaScript = "TreeSitterJavaScript_TreeSitterJavaScript"
        return switch self {
        case .swift: (tree_sitter_swift(), [("TreeSitterSwift_TreeSitterSwift", "highlights.scm")])
        case .typescript: (tree_sitter_typescript(), [("TreeSitterTypeScript_TreeSitterTypeScript", "highlights.scm"), (javaScript, "highlights.scm")])
        case .tsx: (tree_sitter_tsx(), [("TreeSitterTypeScript_TreeSitterTSX", "highlights.scm"), (javaScript, "highlights-jsx.scm"), (javaScript, "highlights.scm")])
        case .javascript: (tree_sitter_javascript(), [(javaScript, "highlights.scm"), (javaScript, "highlights-jsx.scm")])
        case .python: (tree_sitter_python(), [("TreeSitterPython_TreeSitterPython", "highlights.scm")])
        case .go: (tree_sitter_go(), [("TreeSitterGo_TreeSitterGo", "highlights.scm")])
        case .java: (tree_sitter_java(), [("TreeSitterJava_TreeSitterJava", "highlights.scm")])
        case .json: (tree_sitter_json(), [("TreeSitterJSON_TreeSitterJSON", "highlights.scm")])
        case .yaml: (tree_sitter_yaml(), [("TreeSitterYAML_TreeSitterYAML", "highlights.scm")])
        case .markdown: (tree_sitter_markdown(), [("TreeSitterMarkdown_TreeSitterMarkdown", "highlights.scm")])
        }
    }
}

/// Syntax highlighting with tree-sitter. Each grammar and its queries load on first use and stay cached.
public actor SyntaxHighlighter {
    public static let shared = SyntaxHighlighter()

    /// Longer texts (minified or generated code) stay plain.
    static let maxLength = 500_000

    private struct Grammar {
        let language: Language
        let query: Query
    }

    /// A nil value records a grammar that failed to load, so it isn't retried.
    private var grammars: [SyntaxLanguage: Grammar?] = [:]

    public init() {}

    /// Tokens for each line of `text` (split on "\n"); empty when the text can't be highlighted.
    public func highlight(_ text: String, as language: SyntaxLanguage) -> [[SyntaxToken]] {
        guard text.utf16.count <= Self.maxLength, let grammar = grammar(language), let kinds = paint(text, with: grammar) else { return [] }
        var lines: [[SyntaxToken]] = [[]]
        var lineStart = 0
        var runStart = 0
        var runKind: Int8 = -1
        func closeRun(at end: Int) {
            if end > runStart, let kind = SyntaxToken.Kind(rawValue: runKind) {
                lines[lines.count - 1].append(SyntaxToken(kind: kind, range: (runStart - lineStart)..<(end - lineStart)))
            }
        }
        for (offset, unit) in text.utf16.enumerated() {
            if unit == 0x0A {
                closeRun(at: offset)
                lines.append([])
                lineStart = offset + 1
                runStart = offset + 1
                runKind = -1
            } else if kinds[offset] != runKind {
                closeRun(at: offset)
                runStart = offset
                runKind = kinds[offset]
            }
        }
        closeRun(at: kinds.count)
        return lines
    }

    /// Tokens for the lines of a diff, keyed by `DiffLine.id`. Deleted lines are parsed with the rest of the old side and
    /// all other lines with the new side. A blank line separates hunks, so a construct cut off at a hunk's edge stays inside it.
    public func highlight(_ hunks: [DiffHunk], as language: SyntaxLanguage) -> [Int: [SyntaxToken]] {
        var tokens: [Int: [SyntaxToken]] = [:]
        for side in [DiffLine.Kind.deletion, .addition] {
            var ids: [Int?] = []
            var texts: [String] = []
            for hunk in hunks {
                if !ids.isEmpty {
                    ids.append(nil)
                    texts.append("")
                }
                for line in hunk.lines where line.kind == .context || line.kind == side {
                    // The old side keeps only its deletions; context lines take the new side's tokens.
                    ids.append(side == .deletion && line.kind == .context ? nil : line.id)
                    texts.append(line.text)
                }
            }
            guard ids.contains(where: { $0 != nil }) else { continue }
            let lines = highlight(texts.joined(separator: "\n"), as: language)
            for (index, id) in ids.enumerated() where index < lines.count && !lines[index].isEmpty {
                if let id {
                    tokens[id] = lines[index]
                }
            }
        }
        return tokens
    }

    private func grammar(_ language: SyntaxLanguage) -> Grammar? {
        if let cached = grammars[language] {
            return cached
        }
        let loaded = Self.load(language)
        grammars[language] = .some(loaded)
        return loaded
    }

    private static func load(_ syntax: SyntaxLanguage) -> Grammar? {
        let started = ContinuousClock.now
        let (pointer, sources) = syntax.grammar
        let language = Language(pointer)
        var data = Data()
        for source in sources {
            guard let url = queryURL(bundle: source.bundle, file: source.file), let contents = try? Data(contentsOf: url) else {
                log.error("highlight: \(syntax.rawValue, privacy: .public) has no \(source.file, privacy: .public) in \(source.bundle, privacy: .public).bundle")
                return nil
            }
            data += contents + Data("\n".utf8)
        }
        do {
            let query = try Query(language: language, data: data)
            log.notice("highlight: loaded \(syntax.rawValue, privacy: .public) patterns=\(query.patternCount, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
            return Grammar(language: language, query: query)
        } catch {
            log.error("highlight: \(syntax.rawValue, privacy: .public) queries don't compile: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// SwiftPM builds each grammar's queries into a resource bundle: in the app's Resources, or next to the test bundle.
    private static func queryURL(bundle: String, file: String) -> URL? {
        let own = Bundle(for: BundleLocator.self).bundleURL
        let roots = [Bundle.main.resourceURL, own.deletingLastPathComponent(), own.deletingLastPathComponent().deletingLastPathComponent()]
        for root in roots.compactMap({ $0 }) {
            for directory in ["queries", "Contents/Resources/queries"] {
                let url = root.appending(path: "\(bundle).bundle").appending(path: directory).appending(path: file)
                if FileManager.default.isReadableFile(atPath: url.path) {
                    return url
                }
            }
        }
        return nil
    }

    /// The kind at every UTF-16 offset (-1 for plain text). Outer nodes paint before inner ones. On the same node the catch-all
    /// `@variable` yields to any other capture (grammars differ on where they put it), a more specific name beats a less
    /// specific one (`string.special.key` over `string`), and otherwise the later pattern wins, as in tree-sitter's highlighter.
    private func paint(_ text: String, with grammar: Grammar) -> [Int8]? {
        let parser = Parser()
        guard (try? parser.setLanguage(grammar.language)) != nil, let tree = parser.parse(text) else { return nil }
        var captures: [(range: NSRange, isCatchAll: Bool, specificity: Int, pattern: Int, kind: Int8)] = []
        for match in grammar.query.execute(in: tree).resolve(with: Predicate.Context(string: text)) {
            for capture in match.captures {
                guard let paint = Self.paint(for: capture.nameComponents) else { continue }
                captures.append((capture.range, capture.nameComponents == ["variable"], capture.nameComponents.count, capture.patternIndex, paint))
            }
        }
        captures.sort { lhs, rhs in
            if lhs.range.location != rhs.range.location { return lhs.range.location < rhs.range.location }
            if lhs.range.length != rhs.range.length { return lhs.range.length > rhs.range.length }
            if lhs.isCatchAll != rhs.isCatchAll { return lhs.isCatchAll }
            if lhs.specificity != rhs.specificity { return lhs.specificity < rhs.specificity }
            return lhs.pattern < rhs.pattern
        }
        var kinds = [Int8](repeating: -1, count: text.utf16.count)
        for capture in captures {
            let lower = max(0, capture.range.location)
            let upper = min(kinds.count, capture.range.location + capture.range.length)
            guard lower < upper else { continue }
            kinds.replaceSubrange(lower..<upper, with: repeatElement(capture.kind, count: upper - lower))
        }
        return kinds
    }

    /// How a capture paints: a token kind, -1 for plain text (`@variable`, `@none`), or nil to skip it (`@spell`).
    static func paint(for name: [String]) -> Int8? {
        guard let first = name.first, !["spell", "nospell", "conceal"].contains(first) else { return nil }
        let second = name.count > 1 ? name[1] : ""
        let kind: SyntaxToken.Kind? = switch first {
        case "keyword", "conditional", "repeat", "include", "exception", "storageclass", "attribute": .keyword
        case "string", "character", "escape": name.count > 2 && name[2] == "key" ? nil : .string
        case "comment": .comment
        case "number", "float", "boolean", "constant": .number
        case "type", "constructor", "namespace", "module", "tag": .type
        case "function", "method": .function
        case "operator", "punctuation", "delimiter": .punctuation
        case "variable": second == "builtin" ? .keyword : nil
        case "text", "markup":
            switch second {
            case "title", "heading": .keyword
            case "literal", "raw": .string
            case "uri", "reference", "link": .function
            default: nil
            }
        default: nil
        }
        return kind?.rawValue ?? -1
    }
}

private final class BundleLocator {}
