import Foundation

/// Text prepared for fuzzy matching, folded once so each keystroke only compares characters.
/// A query matches when its characters appear in order. As in fzf, a match scores more at the start of a word
/// and in a run, and less across a gap. Case, diacritics and width are ignored.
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

    let folded: [Character]
    /// What a match earns at each position, on top of `Score.match`.
    let bonuses: [Int]

    init(_ text: String) {
        var folded: [Character] = []
        var bonuses: [Int] = []
        var previous: Character?
        for character in text {
            folded.append(Self.fold(character))
            bonuses.append(Self.bonus(character, after: previous))
            previous = character
        }
        self.folded = folded
        self.bonuses = bonuses
    }

    static func fold(_ character: Character) -> Character {
        String(character).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).first ?? character
    }

    private static func bonus(_ character: Character, after previous: Character?) -> Int {
        guard let previous else { return Score.start }
        if previous.isWhitespace {
            return Score.wordStart
        }
        let isWord = character.isLetter || character.isNumber
        if !(previous.isLetter || previous.isNumber) {
            return isWord ? Score.afterDelimiter : 0
        }
        if previous.isLowercase && character.isUppercase || previous.isLetter && character.isNumber {
            return Score.camelCase
        }
        return 0
    }

    /// The best-scoring in-order match of a folded query, with the matched positions; nil when it doesn't match.
    func match(_ query: [Character]) -> (score: Int, positions: [Int])? {
        let count = folded.count
        guard !query.isEmpty, query.count <= count else { return nil }
        var next = 0
        for character in folded where next < query.count && character == query[next] {
            next += 1
        }
        guard next == query.count else { return nil }

        // scores[j]: the best score with the current query character matched at j. `from` records the previous
        // character's position for each, to read the positions back.
        let none = Int.min / 4
        var previous = [Int](repeating: none, count: count)
        var scores = previous
        var from = [[Int]](repeating: [Int](repeating: -1, count: count), count: query.count)
        for (i, wanted) in query.enumerated() {
            // The best previous-character score that reaches j across a gap of at least one character.
            var gap = none
            var gapFrom = -1
            for j in 0..<count {
                if i > 0, j >= 2 {
                    gap -= Score.gapExtension
                    if previous[j - 2] > none, previous[j - 2] - Score.gapStart > gap {
                        gap = previous[j - 2] - Score.gapStart
                        gapFrom = j - 2
                    }
                }
                scores[j] = none
                guard folded[j] == wanted else { continue }
                if i == 0 {
                    scores[j] = Score.match + bonuses[j] * Score.firstCharacterMultiplier
                    continue
                }
                if j >= 1, previous[j - 1] > none {
                    scores[j] = previous[j - 1] + Score.match + max(bonuses[j], Score.consecutive)
                    from[i][j] = j - 1
                }
                if gapFrom >= 0, gap + Score.match + bonuses[j] > scores[j] {
                    scores[j] = gap + Score.match + bonuses[j]
                    from[i][j] = gapFrom
                }
            }
            swap(&previous, &scores)
        }
        guard let end = previous.indices.max(by: { previous[$0] < previous[$1] || previous[$0] == previous[$1] && $0 > $1 }),
              previous[end] > none
        else {
            return nil
        }
        var positions = [Int](repeating: 0, count: query.count)
        var position = end
        for i in query.indices.reversed() {
            positions[i] = position
            position = from[i][position]
        }
        return (previous[end], positions)
    }
}
