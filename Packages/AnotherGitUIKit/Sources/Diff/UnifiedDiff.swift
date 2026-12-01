import Foundation

public struct DiffLine: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case context
        case addition
        case deletion
    }

    /// Position within the file's diff, stable across unified and split layouts.
    public var id: Int
    public var kind: Kind
    public var oldLine: Int?
    public var newLine: Int?
    /// The line without its `+`, `-` or space prefix, and without a trailing CR.
    public var text: String
    /// Set by a following `\ No newline at end of file` marker.
    public var hasNoNewline: Bool

    public init(id: Int, kind: Kind, oldLine: Int?, newLine: Int?, text: String, hasNoNewline: Bool = false) {
        self.id = id
        self.kind = kind
        self.oldLine = oldLine
        self.newLine = newLine
        self.text = text
        self.hasNoNewline = hasNoNewline
    }
}

public struct DiffHunk: Sendable, Equatable, Identifiable {
    public var id: Int
    public var oldStart: Int
    public var oldCount: Int
    public var newStart: Int
    public var newCount: Int
    /// The text after the second `@@`, usually the enclosing function.
    public var section: String
    public var lines: [DiffLine]

    public var header: String {
        "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@\(section.isEmpty ? "" : " \(section)")"
    }
}

/// One row of a side-by-side diff: a deletion paired with the addition that replaced it, or context on both sides.
public struct SplitRow: Sendable, Equatable, Identifiable {
    public var left: DiffLine?
    public var right: DiffLine?
    public var id: Int { left?.id ?? right?.id ?? -1 }
}

public enum UnifiedDiff {
    /// Parses the hunks of a unified diff (a GitHub `patch` field or `git diff` output for one file).
    /// Lines before the first `@@` (such as `diff --git` headers) are skipped.
    public static func parse(_ patch: String) -> [DiffHunk] {
        var hunks: [DiffHunk] = []
        var oldLine = 0
        var newLine = 0
        var nextID = 0
        // "\r\n" is a single Character in Swift, so split on it explicitly for CRLF files.
        for rawLine in patch.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            var line = Substring(rawLine)
            if line.hasSuffix("\r") {
                line = line.dropLast()
            }
            if line.hasPrefix("@@") {
                guard let hunk = header(line, id: hunks.count) else { continue }
                hunks.append(hunk)
                oldLine = hunk.oldStart
                newLine = hunk.newStart
                continue
            }
            guard !hunks.isEmpty else { continue }
            let marker = line.first
            let text = String(line.dropFirst())
            switch marker {
            case "+":
                hunks[hunks.count - 1].lines.append(DiffLine(id: nextID, kind: .addition, oldLine: nil, newLine: newLine, text: text))
                newLine += 1
            case "-":
                hunks[hunks.count - 1].lines.append(DiffLine(id: nextID, kind: .deletion, oldLine: oldLine, newLine: nil, text: text))
                oldLine += 1
            case "\\":
                if !hunks[hunks.count - 1].lines.isEmpty {
                    hunks[hunks.count - 1].lines[hunks[hunks.count - 1].lines.count - 1].hasNoNewline = true
                }
                continue
            case " ", nil:
                // Some tools drop the space prefix of an empty context line.
                let isTrailingEmpty = marker == nil && isComplete(hunks[hunks.count - 1], oldLine: oldLine, newLine: newLine)
                if isTrailingEmpty { continue }
                hunks[hunks.count - 1].lines.append(DiffLine(id: nextID, kind: .context, oldLine: oldLine, newLine: newLine, text: text))
                oldLine += 1
                newLine += 1
            default:
                continue
            }
            nextID += 1
        }
        return hunks
    }

    /// Pairs each run of deletions with the additions that follow it.
    public static func splitRows(_ hunk: DiffHunk) -> [SplitRow] {
        var rows: [SplitRow] = []
        var deletions: [DiffLine] = []
        var additions: [DiffLine] = []
        func flush() {
            for index in 0..<max(deletions.count, additions.count) {
                rows.append(SplitRow(
                    left: index < deletions.count ? deletions[index] : nil,
                    right: index < additions.count ? additions[index] : nil
                ))
            }
            deletions.removeAll()
            additions.removeAll()
        }
        for line in hunk.lines {
            switch line.kind {
            case .deletion:
                if !additions.isEmpty { flush() }
                deletions.append(line)
            case .addition:
                additions.append(line)
            case .context:
                flush()
                rows.append(SplitRow(left: line, right: line))
            }
        }
        flush()
        return rows
    }

    private static func header(_ line: Substring, id: Int) -> DiffHunk? {
        // @@ -oldStart[,oldCount] +newStart[,newCount] @@ section
        let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard parts.count >= 3, parts[0] == "@@", parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else {
            return nil
        }
        func range(_ text: Substring) -> (Int, Int)? {
            let numbers = text.dropFirst().split(separator: ",", maxSplits: 1)
            guard let start = numbers.first.flatMap({ Int($0) }) else { return nil }
            let count = numbers.count > 1 ? Int(numbers[1]) ?? 1 : 1
            return (start, count)
        }
        guard let old = range(parts[1]), let new = range(parts[2]) else {
            return nil
        }
        var section = ""
        if parts.count == 4, let end = parts[3].range(of: "@@") {
            section = parts[3][end.upperBound...].trimmingCharacters(in: .whitespaces)
        }
        return DiffHunk(id: id, oldStart: old.0, oldCount: old.1, newStart: new.0, newCount: new.1, section: section, lines: [])
    }

    private static func isComplete(_ hunk: DiffHunk, oldLine: Int, newLine: Int) -> Bool {
        oldLine >= hunk.oldStart + hunk.oldCount && newLine >= hunk.newStart + hunk.newCount
    }
}
