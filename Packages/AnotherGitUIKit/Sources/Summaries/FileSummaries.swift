import CryptoKit
import Diff
import Foundation
import OSLog
import Synchronization

private let log = Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "Summaries")

/// What the model answered, kept in memory by a hash of what it was asked and the model's variant (M9 step 6). After a
/// push, only the files whose diffs changed are asked again.
public final class SummaryCache: Sendable {
    private let answers = Mutex<[String: String]>([:])
    /// More answers than this, and the cache starts over.
    static let limit = 1_000

    public init() {}

    static func key(variant: String, instructions: String, prompt: String) -> String {
        let digest = SHA256.hash(data: Data((variant + "\u{0}" + instructions + "\u{0}" + prompt).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func answer(for key: String) -> String? {
        answers.withLock { $0[key] }
    }

    func keep(_ answer: String, for key: String) {
        answers.withLock { answers in
            if answers.count >= Self.limit, answers[key] == nil {
                answers.removeAll()
            }
            answers[key] = answer
        }
    }

    public var count: Int {
        answers.withLock { $0.count }
    }

    public func removeAll() {
        answers.withLock { $0.removeAll() }
    }
}

extension ModelRefusal: LocalizedError {
    public var errorDescription: String? {
        "Apple Intelligence declined to read this change. Try again, or read the diff yourself."
    }
}

/// The map and reduce of Explain (M9 step 6): a sentence for each file, then a summary written from the sentences.
/// Measured on the on-device model (2026-12-05), it took 24 to 50 s for 8 to 24 files where packing files into
/// requests took 44 to 150 s, and it credited no code to the wrong file.
extension Summarizer {
    static let fileInstructions = """
    You help a developer review a pull request, one file at a time. Write one sentence, at most 20 words, on what \
    this file's changes do. For code, name the main function or type they touch. For tests, say what they check. For \
    documentation, say what it now explains. Use only what's in the diff.

    Example of the form (its content is made up):
    `Uploader.send(_:)` retries a failed upload three times, waiting longer each time.
    """

    static func summaryInstructions(_ kind: Change.Kind) -> String {
        """
        You explain a \(kind.rawValue) to a developer who is about to review it. You get its title, its description, \
        and its changed files, grouped as code, tests and documentation. Write one sentence on what the \
        \(kind.rawValue) does and why. Then write two to four bullets, each on one theme that several files share, \
        naming the main types or functions. Don't list the files one by one, and don't write headings. Use only \
        what's in the input.

        Example of the form (its content is made up):
        Adds retries to the uploader so a dropped connection doesn't lose files.
        - `Uploader.send(_:)` retries three times, waiting longer each time, and `UploadQueue` keeps failed uploads.
        - Settings gain a retry limit, and the upload sheet shows each retry.
        - Tests cover the retries and the limit.
        """
    }

    func explainByFile(
        _ change: Change, budget: Int,
        progress: @Sendable (SummaryProgress) async -> Void,
        sentence: @Sendable (String, String) async -> Void
    ) async throws -> String {
        let read = Array(change.files.prefix(Self.maxFiles))
        let unread = change.files.dropFirst(Self.maxFiles).map(\.path)
        let total = read.count + 1
        let fileTokens = min(2_000, model.contextSize / 2)
        var sentences = [String](repeating: "", count: read.count)
        var done = 0
        await progress(SummaryProgress(done: 0, total: total))

        // A note, or an answer kept from before, needs no request.
        var pending: [(index: Int, prompt: String, key: String)] = []
        for (index, file) in read.enumerated() {
            var known = Self.note(for: file)
            var prompt = ""
            var key = ""
            if known == nil {
                prompt = Self.prompt(for: file, tokens: fileTokens)
                key = SummaryCache.key(variant: model.variant, instructions: Self.fileInstructions, prompt: prompt)
                known = cache.answer(for: key)
            }
            if let known {
                sentences[index] = known
                done += 1
                await sentence(file.path, known)
                await progress(SummaryProgress(done: done, total: total))
            } else {
                pending.append((index, prompt, key))
            }
        }

        // Files the model didn't give a sentence for, which the summary only names.
        var notRead: [String] = []
        try await withThrowingTaskGroup(of: (Int, String, Bool).self) { group in
            var next = 0
            func startNext() {
                guard next < pending.count else { return }
                let job = pending[next]
                next += 1
                group.addTask { [model, cache] in
                    try Task.checkCancellation()
                    do {
                        let answer = try await model.respond(to: job.prompt, instructions: Self.fileInstructions, maximumTokens: Self.sentenceTokens)
                        let text = Self.oneSentence(answer, input: job.prompt)
                        guard !text.isEmpty else { return (job.index, "No sentence was written.", false) }
                        cache.keep(text, for: job.key)
                        return (job.index, text, true)
                    } catch is ModelRefusal {
                        return (job.index, "Apple Intelligence declined to read this file.", false)
                    }
                }
            }
            for _ in 0..<min(Self.concurrency, pending.count) {
                startNext()
            }
            while let (index, text, isRead) = try await group.next() {
                sentences[index] = text
                if !isRead {
                    notRead.append(read[index].path)
                }
                done += 1
                await sentence(read[index].path, text)
                await progress(SummaryProgress(done: done, total: total))
                startNext()
            }
        }
        try Task.checkCancellation()

        let sentencesRead = zip(read.map(\.path), sentences).filter { !notRead.contains($0.0) }.map { ($0, $1) }
        var prompt = Self.header(change, budget: budget / 4) + Self.grouped(sentencesRead)
        let named = notRead + unread
        if !named.isEmpty {
            prompt += "\n\nAlso changed, not read: " + named.prefix(30).joined(separator: ", ") + (named.count > 30 ? " and \(named.count - 30) more" : "")
        }
        prompt = Self.cut(prompt, toTokens: budget)
        let key = SummaryCache.key(variant: model.variant, instructions: Self.summaryInstructions(change.kind), prompt: prompt)
        if let kept = cache.answer(for: key) {
            await progress(SummaryProgress(done: total, total: total))
            return kept
        }
        let answer = try await model.respond(to: prompt, instructions: Self.summaryInstructions(change.kind), maximumTokens: Self.summaryTokens)
        let summary = Self.withoutMadeUpCode(Self.tidy(answer), input: prompt)
        cache.keep(summary, for: key)
        await progress(SummaryProgress(done: total, total: total))
        return summary
    }

    // MARK: What a file says

    /// What to say about a file without asking the model: its note, or that there's nothing to read.
    static func note(for file: Change.File) -> String? {
        if let note = file.note {
            return note
        }
        guard let hunks = file.hunks else {
            return "Binary file, or too large to show."
        }
        return hunks.isEmpty ? "No lines changed." : nil
    }

    /// One line, with no bullet, and with the code names the input doesn't hold written as plain text.
    static func oneSentence(_ answer: String, input: String) -> String {
        var text = answer.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
        // A bullet marker, with or without a sentence after it.
        while let marker = ["-", "*", "•"].first(where: { text == $0 || text.hasPrefix($0 + " ") }) {
            text = String(text.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        return withoutMadeUpCode(text, input: input)
    }

    // MARK: What a file shows the model

    /// A file's diff for the model, at most about `tokens` long. Whole hunks go in order. A hunk over the room is cut,
    /// never dropped, since a dropped new file got made-up sentences; a new file's outline replaces its lines, and the
    /// sections of the hunks left out are listed.
    static func prompt(for file: Change.File, tokens cap: Int) -> String {
        guard let hunks = file.hunks, !hunks.isEmpty else { return text(file) }
        var text = "File: \(file.path)\n"
        var isInOrder = true
        var leftOut: [String] = []
        for hunk in hunks {
            let whole = Self.text(hunk)
            if isInOrder, tokens(text + whole) <= cap {
                text += whole
            } else if isInOrder, tokens(text) < cap / 2 {
                text += excerpt(of: hunk, isNewFile: hunks.count == 1 && hunk.oldCount == 0, tokens: cap - tokens(text))
                isInOrder = false
            } else {
                isInOrder = false
                let name = hunk.section.isEmpty ? "line \(hunk.newStart)" : hunk.section
                if !leftOut.contains(name) {
                    leftOut.append(name)
                }
            }
        }
        if !leftOut.isEmpty {
            text += "Also changed, not shown: " + leftOut.prefix(12).joined(separator: "; ") + "\n"
        }
        return text
    }

    /// As many of the hunk's lines as fit in `tokens`. A new file too big to show is cut down to its outline first.
    static func excerpt(of hunk: DiffHunk, isNewFile: Bool, tokens room: Int) -> String {
        var lines = hunk.lines
        var text = ""
        if isNewFile {
            let outline = lines.filter { isOutline($0.text) }
            if !outline.isEmpty {
                lines = outline
                text += "(a new file of \(hunk.lines.count) lines, shown as its comments and lines indented at most one level)\n"
            }
        }
        text += hunk.header + "\n"
        for line in lines {
            let row = marker(line.kind) + line.text + "\n"
            if tokens(text + row) > room - 4 {
                text += "[cut short]\n"
                break
            }
            text += row
        }
        return text
    }

    /// In any language: a comment, or a line indented at most one level that holds a letter.
    static func isOutline(_ line: String) -> Bool {
        var indent = 0
        for character in line {
            if character == " " {
                indent += 1
            } else if character == "\t" {
                indent += 4
            } else {
                break
            }
        }
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            return false
        }
        if ["//", "#", "/*", "* ", "\"\"\"", "--"].contains(where: text.hasPrefix) {
            return indent <= 8
        }
        return indent <= 4 && text.contains(where: \.isLetter)
    }

    static func marker(_ kind: DiffLine.Kind) -> String {
        switch kind {
        case .context: " "
        case .addition: "+"
        case .deletion: "-"
        }
    }

    // MARK: What the summary reads

    enum Group: Int, CaseIterable {
        case code, tests, documentation

        var title: String {
            switch self {
            case .code: "Code"
            case .tests: "Tests"
            case .documentation: "Documentation"
            }
        }

        init(path: String) {
            let parts = Summarizer.withoutPlace(path).split(separator: "/").map(String.init)
            let name = parts.last ?? ""
            let stem = name.split(separator: ".").first.map(String.init) ?? name
            let lowered = stem.lowercased()
            let isDocumentation = ["md", "mdx", "markdown", "rst", "adoc"].contains(name.split(separator: ".").last?.lowercased() ?? "")
            // "PaletteTests", "palette_test", "palette.test.ts", "test_palette", "palette_spec", but not "latest".
            let testFolders: Set = ["test", "tests", "__tests__", "spec", "specs"]
            let isTest = parts.dropLast().contains { testFolders.contains($0.lowercased()) }
                || stem.hasSuffix("Test") || stem.hasSuffix("Tests") || stem.hasSuffix("Spec")
                || ["_test", "_tests", "-test", "-tests", "_spec", "-spec"].contains(where: lowered.hasSuffix)
                || lowered.hasPrefix("test_") || lowered.hasPrefix("test-")
                || name.contains(".test.") || name.contains(".spec.")
            self = isTest ? .tests : isDocumentation || parts.first?.lowercased() == "docs" ? .documentation : .code
        }
    }

    /// Uncommitted changes name a file with where it is, as in "README.md (staged)".
    static func withoutPlace(_ path: String) -> String {
        guard path.hasSuffix(")"), let open = path.range(of: " (", options: .backwards) else { return path }
        return String(path[..<open.lowerBound])
    }

    /// The sentences as code, then tests, then documentation: a plan's sentence describes more than the change, and
    /// once misled the summary when it came first.
    static func grouped(_ files: [(path: String, sentence: String)]) -> String {
        Group.allCases.compactMap { group -> String? in
            let rows = files.filter { Group(path: $0.path) == group }.map { "- \($0.path): \($0.sentence)" }
            return rows.isEmpty ? nil : group.title + ":\n" + rows.joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }

    // MARK: Names the model made up

    /// The code spans in `answer` that `input` doesn't hold, such as a function the model invented.
    static func madeUpCode(in answer: String, input: String) -> [String] {
        let pieces = answer.split(separator: "`", omittingEmptySubsequences: false).map(String.init)
        return pieces.indices.filter { !$0.isMultiple(of: 2) && $0 < pieces.count - 1 }.map { pieces[$0] }.filter { span in
            if input.contains(span) {
                return false
            }
            let base = span.split(separator: "(").first.map(String.init) ?? span
            let last = base.split(separator: ".").last.map(String.init) ?? base
            return !(input.contains(base) || (last.count > 2 && input.contains(last)))
        }
    }

    /// `answer` with the made-up names written without code style, so nothing vouches for them. The count is logged.
    static func withoutMadeUpCode(_ answer: String, input: String) -> String {
        let madeUp = Set(madeUpCode(in: answer, input: input))
        guard !madeUp.isEmpty else { return answer }
        log.notice("summaries: \(madeUp.count, privacy: .public) quoted names aren't in the input")
        var text = answer
        for span in madeUp {
            text = text.replacingOccurrences(of: "`\(span)`", with: span)
        }
        return text
    }
}
