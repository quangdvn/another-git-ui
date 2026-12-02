import Foundation

extension UnifiedDiff {
    /// Below this share of matching characters, a pair of lines counts as rewritten and gets no word marks.
    static let minimumSimilarity = 0.4
    /// Longer lines aren't compared, so a minified file can't stall the diff.
    static let maximumComparedLength = 1_000

    /// The changed words of each line, as UTF-16 ranges keyed by `DiffLine.id`. Within each run of deletions followed
    /// by additions, the i-th removed line is compared with the i-th added line, as GitHub does.
    public static func wordChanges(in hunk: DiffHunk) -> [Int: [Range<Int>]] {
        var changes: [Int: [Range<Int>]] = [:]
        var deletions: [DiffLine] = []
        var additions: [DiffLine] = []
        func flush() {
            for (old, new) in zip(deletions, additions) {
                guard let (removed, added) = wordChanges(old.text, new.text) else { continue }
                if !removed.isEmpty { changes[old.id] = removed }
                if !added.isEmpty { changes[new.id] = added }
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
            }
        }
        flush()
        return changes
    }

    /// The ranges that differ between two versions of a line, or nil when they're too different (or too long) to mark.
    static func wordChanges(_ old: String, _ new: String) -> (removed: [Range<Int>], added: [Range<Int>])? {
        let oldUnits = Array(old.utf16)
        let newUnits = Array(new.utf16)
        guard oldUnits.count <= maximumComparedLength, newUnits.count <= maximumComparedLength, oldUnits != newUnits else { return nil }
        let oldTokens = tokens(oldUnits)
        let newTokens = tokens(newUnits)
        let common = commonTokens(oldTokens, newTokens, oldUnits, newUnits)
        let matched = common.reduce(0) { $0 + oldTokens[$1.old].count }
        let total = oldUnits.count + newUnits.count
        guard total > 0, Double(2 * matched) / Double(total) >= minimumSimilarity else { return nil }
        let removed = merge(oldTokens, keeping: Set(common.map(\.old)), units: oldUnits)
        let added = merge(newTokens, keeping: Set(common.map(\.new)), units: newUnits)
        return (removed, added)
    }

    /// Words (letters, digits, `_`), runs of whitespace, and single other characters, as UTF-16 ranges.
    static func tokens(_ units: [UTF16.CodeUnit]) -> [Range<Int>] {
        enum Class { case word, space, other }
        func kind(_ unit: UTF16.CodeUnit) -> Class {
            switch unit {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x5F: .word
            case 0x20, 0x09: .space
            // Non-ASCII units (accents, CJK, surrogate halves) join words so a character is never split.
            case 0x80...: .word
            default: .other
            }
        }
        var result: [Range<Int>] = []
        var start = 0
        while start < units.count {
            let current = kind(units[start])
            var end = start + 1
            if current != .other {
                while end < units.count, kind(units[end]) == current { end += 1 }
            }
            result.append(start..<end)
            start = end
        }
        return result
    }

    /// Index pairs of the longest common subsequence of tokens. A shared prefix and suffix are matched first, so
    /// the table only covers the middle that changed.
    static func commonTokens(_ old: [Range<Int>], _ new: [Range<Int>], _ oldUnits: [UTF16.CodeUnit], _ newUnits: [UTF16.CodeUnit]) -> [(old: Int, new: Int)] {
        func same(_ i: Int, _ j: Int) -> Bool { oldUnits[old[i]] == newUnits[new[j]] }
        var prefix = 0
        while prefix < old.count, prefix < new.count, same(prefix, prefix) { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix, same(old.count - 1 - suffix, new.count - 1 - suffix) { suffix += 1 }
        let rows = old.count - prefix - suffix
        let columns = new.count - prefix - suffix
        var pairs = (0..<prefix).map { (old: $0, new: $0) }
        if rows > 0, columns > 0 {
            // lengths[i][j]: the LCS length of old[prefix + i...] and new[prefix + j...] within the middle.
            var lengths = [[Int]](repeating: [Int](repeating: 0, count: columns + 1), count: rows + 1)
            for i in stride(from: rows - 1, through: 0, by: -1) {
                for j in stride(from: columns - 1, through: 0, by: -1) {
                    lengths[i][j] = same(prefix + i, prefix + j) ? lengths[i + 1][j + 1] + 1 : max(lengths[i + 1][j], lengths[i][j + 1])
                }
            }
            var i = 0
            var j = 0
            while i < rows, j < columns {
                if same(prefix + i, prefix + j) {
                    pairs.append((prefix + i, prefix + j))
                    i += 1
                    j += 1
                } else if lengths[i + 1][j] >= lengths[i][j + 1] {
                    i += 1
                } else {
                    j += 1
                }
            }
        }
        pairs += (0..<suffix).map { (old: old.count - suffix + $0, new: new.count - suffix + $0) }
        return pairs
    }

    /// The tokens not in `keeping`, joined into ranges. Whitespace between two changed tokens joins them, so a
    /// changed phrase reads as one mark.
    static func merge(_ tokens: [Range<Int>], keeping: Set<Int>, units: [UTF16.CodeUnit]) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var pending: Range<Int>?
        var gap: Range<Int>?
        for (index, token) in tokens.enumerated() {
            if !keeping.contains(index) {
                if let current = pending {
                    pending = current.lowerBound..<token.upperBound
                } else {
                    pending = token
                }
                gap = nil
            } else if pending != nil, gap == nil, units[token].allSatisfy({ $0 == 0x20 || $0 == 0x09 }) {
                gap = token
            } else if let current = pending {
                ranges.append(current)
                pending = nil
                gap = nil
            }
        }
        if let pending {
            ranges.append(pending)
        }
        return ranges
    }
}
