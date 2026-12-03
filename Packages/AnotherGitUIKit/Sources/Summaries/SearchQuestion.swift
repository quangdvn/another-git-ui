import Foundation
import FoundationModels

/// The parts of a history search a question asks for (M8), such as `change:merge_commit_sha` for "when did we drop the
/// merge_commit_sha field". The search field shows them, to check and edit, before the search runs.
public struct SearchParts: Sendable, Equatable {
    public var words: [String]
    public var author: String?
    public var file: String?
    /// Days as `YYYY-MM-DD`.
    public var after: String?
    public var before: String?
    public var change: String?

    public init(words: [String] = [], author: String? = nil, file: String? = nil, after: String? = nil, before: String? = nil, change: String? = nil) {
        self.words = words
        self.author = author
        self.file = file
        self.after = after
        self.before = before
        self.change = change
    }

    /// As typed in the search field: `login page author:Ada`.
    public var text: String {
        var parts = words.map(Self.quoted)
        let qualifiers: [(String, String?)] = [("author", author), ("file", file), ("after", after), ("before", before), ("change", change)]
        for (name, value) in qualifiers {
            if let value {
                parts.append("\(name):\(Self.quoted(value))")
            }
        }
        return parts.joined(separator: " ")
    }

    /// Words that only say what kind of question it is.
    static let questionWords: Set<String> = [
        "a", "about", "added", "ago", "an", "by", "change", "changed", "changes", "commit", "commits", "did", "file", "files", "for", "from",
        "in", "last", "month", "of", "on", "removed", "since", "the", "to", "we", "week", "what", "when", "which", "who", "why", "year",
    ]

    /// Only what the question names: a small model can make up an author, a path or code to look for. Dates are worked
    /// out from the question, so they need a time in it ("last month", "since 2024") and have to be days in order. The
    /// change has to look like code, or be quoted in the question: verbs such as "drop" aren't.
    public func keeping(onlyWhatsIn question: String) -> SearchParts {
        let asked = question.lowercased()
        func named(_ value: String?) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), value.count > 1, asked.contains(value.lowercased()) else { return nil }
            return value
        }
        let mentionsTime = asked.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { word in
            Self.timeWords.contains(String(word)) || word.wholeMatch(of: /(19|20)\d\d/) != nil
        }
        func day(_ value: String?) -> String? {
            guard mentionsTime, let value, value.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil else { return nil }
            return value
        }
        let change = named(change).flatMap { change in
            Self.isCode(change) || asked.contains("`\(change.lowercased())`") || asked.contains("\"\(change.lowercased())\"") ? change : nil
        }
        var kept = SearchParts(author: named(author), file: named(file), after: day(after), before: day(before), change: change)
        if let after = kept.after, let before = kept.before, before <= after {
            kept.before = nil
        }
        let taken = Set([kept.author, kept.file, kept.change].compactMap { $0?.lowercased() })
        kept.words = words.compactMap(named).filter { !Self.questionWords.contains($0.lowercased()) && !taken.contains($0.lowercased()) }
        return kept
    }

    static let timeWords: Set<String> = [
        "ago", "since", "before", "after", "until", "yesterday", "today", "day", "days", "week", "weeks", "month", "months", "year", "years",
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "jan", "feb", "mar", "apr", "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec",
    ]

    /// Fills in what the model left out but the question shows by its form: a path (`builtin/log.c`, `README.md`) as
    /// the file, and code (`merge_commit_sha`, `retryCount`, `parse()`) as the change. Words taken by them go.
    public func completing(from question: String) -> SearchParts {
        var completed = self
        let tokens = question.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "`'\"?!,;:()").union(.whitespaces)) }
        if completed.file == nil {
            completed.file = tokens.first(where: Self.isPath)
        }
        if completed.change == nil {
            completed.change = question.split(whereSeparator: \.isWhitespace)
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "`'\"?!,;:").union(.whitespaces)) }
                .first(where: Self.isCode)
        }
        let taken = [completed.file, completed.change].compactMap { $0?.lowercased() }
        completed.words.removeAll { word in taken.contains { $0.contains(word.lowercased()) } }
        return completed
    }

    /// `src/app.swift`, `docs/`, or a name with an extension that starts with a letter (`log.c`), not `v0.5.0`.
    static func isPath(_ token: String) -> Bool {
        guard token.count > 2, !token.hasPrefix("http") else { return false }
        if token.contains("/") {
            return token.contains(where: \.isLetter)
        }
        return token.wholeMatch(of: /[\w-]+(\.[\w-]+)*\.[A-Za-z][A-Za-z0-9]{0,5}/) != nil
    }

    /// `snake_case`, `lowerCamelCase` or `call()`.
    static func isCode(_ token: String) -> Bool {
        guard token.count > 2, !isPath(token) else { return false }
        if token.hasSuffix("()") || token.contains("_") && token.contains(where: \.isLetter) {
            return true
        }
        guard let first = token.first, first.isLowercase else { return false }
        return token.contains(where: \.isUppercase) && token.allSatisfy { $0.isLetter || $0.isNumber }
    }

    private static func quoted(_ value: String) -> String {
        value.contains(where: \.isWhitespace) ? "\"\(value)\"" : value
    }
}

/// Turns a question about a repository's history into a search's parts.
public protocol SearchAsker: Sendable {
    func parts(for question: String, today: Date) async throws -> SearchParts
}

/// Apple Intelligence on this Mac, with guided generation, so the answer always has a search's shape. Asked for plain
/// text, the model wrote `git log` commands and made up qualifiers (checked 2026-12-03).
public struct FoundationSearchAsker: SearchAsker {
    /// Throws `SummaryError.unavailable` saying why when the model can't be used.
    public init() throws {
        if let reason = FoundationTextModel.unavailableReason {
            throw SummaryError.unavailable(reason)
        }
    }

    public func parts(for question: String, today: Date) async throws -> SearchParts {
        let session = LanguageModelSession(model: .default, instructions: Instructions(Self.instructions(today: today)))
        let plan = try await session.respond(to: question, generating: SearchPlan.self, options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 150)).content
        func value(_ text: String) -> String? {
            text.isEmpty ? nil : text
        }
        return SearchParts(words: plan.words, author: value(plan.author), file: value(plan.file), after: value(plan.after), before: value(plan.before),
                           change: value(plan.change))
            .keeping(onlyWhatsIn: question)
            .completing(from: question)
    }

    static func instructions(today: Date) -> String {
        let day = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
        let lastWeek = today.addingTimeInterval(-7 * 86_400).formatted(day)
        return """
            You turn a question about a project's past changes into a search of its commits. Fill in only what the \
            question says. Today is \(today.formatted(day)).
            Examples:
            "commits by Ada about the login page": words login, page; author Ada.
            "what changed in src/app.swift last week": file src/app.swift; after \(lastWeek).
            "when did we drop the retry_count field": change retry_count.
            """
    }
}

@Generable
struct SearchPlan {
    @Guide(description: "Words from the question to find in commit messages, such as login or crash. Leave out names, paths, dates, code and question words.")
    var words: [String]
    @Guide(description: "The name of the person who made the commits, or empty when the question names none")
    var author: String
    @Guide(description: "The file or folder path the question names, such as src/app.swift, or empty")
    var file: String
    @Guide(description: "The first day to include as YYYY-MM-DD, worked out from a time such as last month, or empty")
    var after: String
    @Guide(description: "The day to stop before as YYYY-MM-DD, or empty")
    var before: String
    @Guide(description: "Code that was added or removed, such as merge_commit_sha or retryCount, when the question asks when code changed, or empty")
    var change: String
}
