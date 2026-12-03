import Foundation

/// Text prepared for fuzzy matching, folded once so each keystroke only compares numbers.
/// A query matches when its characters appear in order, as one run anywhere, or starting a word and jumping only
/// within a word or to the start of a later one (QA F24: "ice" no longer finds the letters scattered through "Link a
/// local clone"). A word starts after a space or punctuation, at a capital in camelCase, or at a digit after letters.
/// As in fzf, a match scores more at the start of a word and in a run, and less across a gap. Case, diacritics and
/// width are ignored.
struct FuzzyText: Sendable {
    enum Score {
        static let match = 16
        static let start = 12
        static let wordStart = 10
        static let afterDelimiter = 9
        static let camelCase = 7
        static let consecutive = 4
        static let gapStart = 3
        static let gapExtension = 1
        /// The first query character counts its bonus this many times, so where a match begins matters most.
        static let firstCharacterMultiplier = 2
    }

    /// Each character, folded, as one number: a palette in a big repository holds thousands of names, and comparing
    /// `Character`s costs far more.
    let folded: [UInt32]
    /// What a match earns at each position, on top of `Score.match`; above zero where a word starts.
    let bonuses: [Int8]

    init(_ text: String) {
        var folded: [UInt32] = []
        var bonuses: [Int8] = []
        folded.reserveCapacity(text.utf8.count)
        bonuses.reserveCapacity(text.utf8.count)
        var previous: Kind?
        for character in text {
            let kind = Kind(character)
            bonuses.append(Int8(Self.bonus(kind, after: previous)))
            folded.append(Self.fold(character))
            previous = kind
        }
        self.folded = folded
        self.bonuses = bonuses
    }

    /// What `bonus` needs to know about a character, read directly for ASCII.
    struct Kind {
        var isWhitespace: Bool
        var isWord: Bool
        var isLowercase: Bool
        var isUppercase: Bool
        var isNumber: Bool

        init(_ character: Character) {
            if let ascii = character.asciiValue {
                let isLower = (97...122).contains(ascii)
                let isUpper = (65...90).contains(ascii)
                let isDigit = (48...57).contains(ascii)
                isWhitespace = ascii == 32 || (9...13).contains(ascii)
                isWord = isLower || isUpper || isDigit
                isLowercase = isLower
                isUppercase = isUpper
                isNumber = isDigit
            } else {
                isWhitespace = character.isWhitespace
                isWord = character.isLetter || character.isNumber
                isLowercase = character.isLowercase
                isUppercase = character.isUppercase
                isNumber = character.isNumber
            }
        }
    }

    /// ASCII is lowercased directly; anything else is folded by Foundation, and its first scalar kept.
    static func fold(_ character: Character) -> UInt32 {
        if let ascii = character.asciiValue {
            return UInt32((65...90).contains(ascii) ? ascii + 32 : ascii)
        }
        let folded = String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return (folded.unicodeScalars.first ?? character.unicodeScalars.first!).value
    }

    static func fold(_ text: some StringProtocol) -> [UInt32] {
        text.map(fold)
    }

    private static func bonus(_ kind: Kind, after previous: Kind?) -> Int {
        guard let previous else { return Score.start }
        if previous.isWhitespace {
            return Score.wordStart
        }
        if !previous.isWord {
            return kind.isWord ? Score.afterDelimiter : 0
        }
        if previous.isLowercase && kind.isUppercase || !previous.isNumber && kind.isNumber {
            return Score.camelCase
        }
        return 0
    }

    /// The best-scoring match of a folded query, with the matched positions; nil when it doesn't match.
    func match(_ query: [UInt32]) -> (score: Int, positions: [Int])? {
        guard isSubsequence(query) else { return nil }
        var best = wordMatch(query, tracksPositions: true)
        if let run = bestRun(query), run.score > best?.score ?? .min {
            best = (run.score, Array(run.start..<run.start + query.count))
        }
        return best
    }

    /// The best match's score alone, which costs less: the palette scores every item, and finds the positions of the
    /// ones it shows.
    func score(_ query: [UInt32]) -> Int? {
        guard isSubsequence(query) else { return nil }
        let word = wordMatch(query, tracksPositions: false)?.score
        let run = bestRun(query)?.score
        return switch (word, run) {
        case let (word?, run?): max(word, run)
        case let (word?, nil): word
        case let (nil, run?): run
        case (nil, nil): nil
        }
    }

    private func isSubsequence(_ query: [UInt32]) -> Bool {
        guard !query.isEmpty, query.count <= folded.count else { return false }
        var next = 0
        for character in folded where character == query[next] {
            next += 1
            if next == query.count {
                return true
            }
        }
        return false
    }

    /// The best match that starts a word and leaves a word only for the start of a later one.
    private func wordMatch(_ query: [UInt32], tracksPositions: Bool) -> (score: Int, positions: [Int])? {
        let count = folded.count
        // scores[j]: the best score with the current query character matched at j. `from` records the previous
        // character's position for each, row by row, to read the positions back.
        let none = Int.min / 4
        var previous = [Int](repeating: none, count: count)
        var scores = previous
        var from = tracksPositions ? [Int](repeating: -1, count: count * query.count) : []
        for (i, wanted) in query.enumerated() {
            // The best previous-character score that reaches j across a gap of at least one character: from anywhere,
            // for a j that starts a word, or from inside j's word.
            var gap = none
            var gapFrom = -1
            var wordGap = none
            var wordGapFrom = -1
            var wordStart = 0
            for j in 0..<count {
                let bonus = Int(bonuses[j])
                if bonus > 0 {
                    wordStart = j
                }
                if i > 0, j >= 2 {
                    gap -= Score.gapExtension
                    wordGap -= Score.gapExtension
                    if previous[j - 2] > none {
                        let candidate = previous[j - 2] - Score.gapStart
                        if candidate > gap {
                            gap = candidate
                            gapFrom = j - 2
                        }
                        if j - 2 >= wordStart, candidate > wordGap {
                            wordGap = candidate
                            wordGapFrom = j - 2
                        }
                    }
                }
                if wordStart == j {
                    wordGap = none
                    wordGapFrom = -1
                }
                scores[j] = none
                guard folded[j] == wanted else { continue }
                if i == 0 {
                    if bonus > 0 {
                        scores[j] = Score.match + bonus * Score.firstCharacterMultiplier
                    }
                    continue
                }
                if j >= 1, previous[j - 1] > none {
                    scores[j] = previous[j - 1] + Score.match + max(bonus, Score.consecutive)
                    if tracksPositions {
                        from[i * count + j] = j - 1
                    }
                }
                let (reach, reachFrom) = wordStart == j ? (gap, gapFrom) : (wordGap, wordGapFrom)
                if reachFrom >= 0, reach + Score.match + bonus > scores[j] {
                    scores[j] = reach + Score.match + bonus
                    if tracksPositions {
                        from[i * count + j] = reachFrom
                    }
                }
            }
            swap(&previous, &scores)
        }
        guard let end = previous.indices.max(by: { previous[$0] < previous[$1] || previous[$0] == previous[$1] && $0 > $1 }),
              previous[end] > none
        else {
            return nil
        }
        guard tracksPositions else { return (previous[end], []) }
        var positions = [Int](repeating: 0, count: query.count)
        var position = end
        for i in query.indices.reversed() {
            positions[i] = position
            position = from[i * count + position]
        }
        return (previous[end], positions)
    }

    /// The best place where the whole query is one run, inside a word or not.
    private func bestRun(_ query: [UInt32]) -> (score: Int, start: Int)? {
        var best: (score: Int, start: Int)?
        for start in 0...(folded.count - query.count) where folded[start] == query[0] {
            guard folded[start..<start + query.count].elementsEqual(query) else { continue }
            var score = Score.match + Int(bonuses[start]) * Score.firstCharacterMultiplier
            for offset in 1..<query.count {
                score += Score.match + max(Int(bonuses[start + offset]), Score.consecutive)
            }
            if score > best?.score ?? .min {
                best = (score, start)
            }
        }
        return best
    }
}
