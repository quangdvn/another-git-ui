import Diff
import Foundation

/// A language model that answers a prompt with text: Apple's Foundation Models in the app, a fake in tests.
public protocol TextModel: Sendable {
    /// What one request can hold, in tokens: the instructions, the prompt and the answer together.
    var contextSize: Int { get }
    /// Says who wrote the summary, e.g. "Apple Intelligence on this Mac".
    var name: String { get }
    /// Which model answers, so a saved answer isn't reused after the model changes (M9 step 6).
    var variant: String { get }
    /// `maximumTokens` bounds the answer, which is most of a request's time on this Mac's model.
    func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String
}

extension TextModel {
    public var variant: String { name }
}

/// A request the model declined to answer, such as Foundation Models' guardrails "May contain unsafe content". The
/// summarizer writes a note for that file and goes on with the others.
public struct ModelRefusal: Error, Equatable {
    public init() {}
}

/// A pull request, a commit or uncommitted changes: what its author wrote, and each changed file's diff.
public struct Change: Sendable, Equatable {
    /// Read in the prompts, as in "what the work in progress does".
    public enum Kind: String, Sendable {
        case pullRequest = "pull request"
        case commit
        case workingChanges = "work in progress"
        /// A branch's changes against its base (M8).
        case branch
        /// A stash's changes against the commit it was made on, with its untracked files (M8).
        case stash
    }

    public struct File: Sendable, Equatable {
        public var path: String
        /// Nil for a binary file, or one whose diff was too large to load.
        public var hunks: [DiffHunk]?
        /// What to say about the file instead of asking the model, such as "Generated file." (M9 step 6).
        public var note: String?

        public init(path: String, hunks: [DiffHunk]?, note: String? = nil) {
            self.path = path
            self.hunks = hunks
            self.note = note
        }
    }

    public var kind: Kind
    public var title: String
    public var description: String
    public var files: [File]

    public init(kind: Kind, title: String, description: String, files: [File]) {
        self.kind = kind
        self.title = title
        self.description = description
        self.files = files
    }
}

public struct SummaryProgress: Sendable, Equatable {
    public var done: Int
    public var total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

/// Explains a change for someone about to review it. A change of several files is read a file at a time, each file
/// getting a sentence, and then its summary is written from those sentences (M9 step 6). One file, or none, goes in a
/// single request.
public struct Summarizer: Sendable {
    /// Tokens kept for the instructions and the answer.
    static let reserve = 900
    static let answerTokens = 450
    /// A file's sentence, and the summary written from them.
    static let sentenceTokens = 60
    static let summaryTokens = 250
    /// At most this many files are read; the rest are named. Two requests at a time were 11% faster than one, four no
    /// better (measured on the on-device model, 2026-12-05).
    static let maxFiles = 40
    static let concurrency = 2

    let model: any TextModel
    let cache: SummaryCache

    /// A `cache` kept between runs makes a second run, after a push, read only the files that changed.
    public init(model: any TextModel, cache: SummaryCache = SummaryCache()) {
        self.model = model
        self.cache = cache
    }

    /// Rough and on the safe side: code averages more than three bytes per token.
    static func tokens(_ text: String) -> Int {
        (text.utf8.count + 2) / 3
    }

    /// `progress` is awaited, so a caller on the main actor sees the steps in order, and so is `sentence`, called with
    /// a file's path and its sentence as each one arrives.
    public func explain(
        _ change: Change,
        progress: @Sendable (SummaryProgress) async -> Void = { _ in },
        sentence: @Sendable (String, String) async -> Void = { _, _ in }
    ) async throws -> String {
        let budget = max(model.contextSize - Self.reserve, 256)
        if change.files.count > 1 {
            return try await explainByFile(change, budget: budget, progress: progress, sentence: sentence)
        }
        let header = Self.header(change, budget: budget / 4)
        // A file with a note, such as a lockfile, is named, not sent whole.
        let body = change.files.first.map { file in
            file.note.map { "File: \(file.path): \($0)\n" } ?? Self.prompt(for: file, tokens: budget - Self.tokens(header) - 8)
        } ?? ""
        await progress(SummaryProgress(done: 0, total: 1))
        let answer = try await model.respond(to: header + "Changes:\n" + body, instructions: Self.explainInstructions(change.kind), maximumTokens: Self.answerTokens)
        await progress(SummaryProgress(done: 1, total: 1))
        return Self.tidy(answer)
    }

    /// One "- " per bullet (the model sometimes repeats the parts' markers, as in "- - Added …"), and no
    /// trailing spaces or blank lines at either end.
    static func tidy(_ answer: String) -> String {
        answer.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            var text = line.trimmingCharacters(in: .whitespaces)
            var isBullet = false
            while let marker = ["- ", "* ", "• "].first(where: text.hasPrefix) {
                text = text.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
                isBullet = true
            }
            // "**Check**:" or "**Check:**", so the view can tell the bullet to look at.
            for label in ["**Check**:", "**Check:**"] where text.hasPrefix(label) {
                text = "Check:" + text.dropFirst(label.count)
            }
            return isBullet || text.hasPrefix("Check:") ? "- " + text : text
        }
        .joined(separator: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func header(_ change: Change, budget: Int) -> String {
        let description = change.description.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Title: \(change.title)\n\nDescription:\n\(description.isEmpty ? "(none)" : cut(description, toTokens: budget))\n\n"
    }

    /// The file's diff in unified form, or a note that there's nothing to read.
    static func text(_ file: Change.File) -> String {
        guard let hunks = file.hunks, !hunks.isEmpty else {
            return "File: \(file.path) (binary or too large to show)\n"
        }
        return "File: \(file.path)\n" + hunks.map(text).joined()
    }

    static func text(_ hunk: DiffHunk) -> String {
        var text = hunk.header + "\n"
        for line in hunk.lines {
            text += marker(line.kind) + line.text + "\n"
        }
        return text
    }

    static func cut(_ text: String, toTokens tokens: Int) -> String {
        let limit = tokens * 3
        guard text.utf8.count > limit else { return text }
        var count = 0
        return String(text.prefix { character in
            count += character.utf8.count
            return count <= limit
        })
    }

    /// Small models follow an example better than a list of rules or a template with placeholders, which they
    /// copy as labels.
    static let example = """
    Example of the form (its content is made up):
    Adds retries to the uploader so a dropped connection doesn't lose files.
    - `Uploader.send(_:)` retries three times, waiting longer each time.
    - `UploadQueue` keeps a failed upload until it goes through.
    - Check: nothing caps the total wait.
    """

    static func explainInstructions(_ kind: Change.Kind) -> String {
        """
        You explain code changes to a developer who is about to review them. Write one sentence on what the \
        \(kind.rawValue) does and why, then two to five bullets on its main changes, naming the code they touch. \
        End with a "Check:" bullet only if something deserves a careful look. Use only what's in the input, and \
        don't guess.

        \(example)
        """
    }
}
