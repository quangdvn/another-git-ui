import Diff
import Foundation

/// A language model that answers a prompt with text: Apple's Foundation Models in the app, a fake in tests.
public protocol TextModel: Sendable {
    /// What one request can hold, in tokens: the instructions, the prompt and the answer together.
    var contextSize: Int { get }
    /// Says who wrote the summary, e.g. "Apple Intelligence on this Mac".
    var name: String { get }
    /// `maximumTokens` bounds the answer, which is most of a request's time on this Mac's model.
    func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String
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

        public init(path: String, hunks: [DiffHunk]?) {
            self.path = path
            self.hunks = hunks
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

/// Explains a change for someone about to review it. A change that fits the model's context goes in one request.
/// A longer one is summarized in parts (whole files packed together, a file too big for a part cut short), at most
/// `maxParts` of them, and then the parts' summaries are combined.
public struct Summarizer: Sendable {
    public static let maxParts = 8
    /// Tokens kept for the instructions and the answer.
    static let reserve = 900
    /// A part's few bullets, and the final explanation.
    static let partAnswerTokens = 200
    static let answerTokens = 450

    let model: any TextModel

    public init(model: any TextModel) {
        self.model = model
    }

    /// Rough and on the safe side: code averages more than three bytes per token.
    static func tokens(_ text: String) -> Int {
        (text.utf8.count + 2) / 3
    }

    /// `progress` is awaited, so a caller on the main actor sees the steps in order.
    public func explain(_ change: Change, progress: @Sendable (SummaryProgress) async -> Void = { _ in }) async throws -> String {
        let budget = max(model.contextSize - Self.reserve, 256)
        let header = Self.header(change, budget: budget / 4)
        let files = change.files.map(Self.text)
        let whole = header + "Changes:\n" + files.joined()
        if Self.tokens(whole) <= budget {
            await progress(SummaryProgress(done: 0, total: 1))
            let answer = try await model.respond(to: whole, instructions: Self.explainInstructions(change.kind), maximumTokens: Self.answerTokens)
            await progress(SummaryProgress(done: 1, total: 1))
            return Self.tidy(answer)
        }

        let (parts, unread) = Self.pack(files, paths: change.files.map(\.path), budget: budget)
        let total = parts.count + 1
        var summaries: [String] = []
        for (index, part) in parts.enumerated() {
            await progress(SummaryProgress(done: index, total: total))
            let summary = try await model.respond(to: part, instructions: Self.partInstructions(change.kind), maximumTokens: Self.partAnswerTokens)
            summaries.append(Self.tidy(summary))
        }
        await progress(SummaryProgress(done: parts.count, total: total))
        var combined = header + "Summaries of the changes, part by part:\n" + summaries.joined(separator: "\n")
        if !unread.isEmpty {
            combined += "\n\nAlso changed, not read: " + unread.joined(separator: ", ")
        }
        let answer = try await model.respond(to: Self.cut(combined, toTokens: budget), instructions: Self.combineInstructions(change.kind), maximumTokens: Self.answerTokens)
        await progress(SummaryProgress(done: total, total: total))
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
        var text = "File: \(file.path)\n"
        for hunk in hunks {
            text += hunk.header + "\n"
            for line in hunk.lines {
                let prefix = switch line.kind {
                case .context: " "
                case .addition: "+"
                case .deletion: "-"
                }
                text += prefix + line.text + "\n"
            }
        }
        return text
    }

    /// Files in order, packed into parts that fit the budget. Files past `maxParts` parts are listed by path only.
    static func pack(_ files: [String], paths: [String], budget: Int) -> (parts: [String], unread: [String]) {
        var parts: [String] = []
        var current = ""
        var unread: [String] = []
        for (file, path) in zip(files, paths) {
            let text = tokens(file) > budget ? cut(file, toTokens: budget - 8) + "\n[cut short]\n" : file
            if !current.isEmpty, tokens(current + text) > budget {
                parts.append(current)
                current = ""
            }
            if parts.count == maxParts {
                unread.append(path)
            } else {
                current += text
            }
        }
        if !current.isEmpty {
            parts.append(current)
        }
        return (parts, unread)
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

    static func partInstructions(_ kind: Change.Kind) -> String {
        """
        Summarize these changes, which are part of a \(kind.rawValue), in at most four bullets that start with \
        "- " and name the file, function or type each change touches. Use only what's in the input.
        """
    }

    static func combineInstructions(_ kind: Change.Kind) -> String {
        """
        You explain code changes to a developer who is about to review them. You get the \(kind.rawValue)'s \
        description and summaries of its changes, part by part. Write one sentence on what the \(kind.rawValue) \
        does and why, then three to six bullets on its main changes, naming the code they touch. End with a \
        "Check:" bullet only if something deserves a careful look. Use only what's in the input, and don't guess.

        \(example)
        """
    }
}
