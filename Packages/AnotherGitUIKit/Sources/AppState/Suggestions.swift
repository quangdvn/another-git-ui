import Foundation
import GitHubAPI

/// A change a review comment suggests in a `suggestion` block (M9): the head's lines it replaces, and what with.
public struct ReviewSuggestion: Sendable, Equatable, Identifiable {
    /// The comment's ID.
    public var id: String
    public var threadID: String
    public var path: String
    /// 1-based, in the file at the pull request's head.
    public var lines: ClosedRange<Int>
    /// The new lines; none deletes the old ones.
    public var replacement: [String]
    public var author: String?
    public var copilotSeverity: PullRequestDetail.CopilotSeverity?
    public var canResolveThread: Bool

    public func overlaps(_ other: ReviewSuggestion) -> Bool {
        path == other.path && lines.overlaps(other.lines)
    }

    /// The suggestions that can still be applied: in unresolved threads that aren't outdated, on the new side, one block
    /// to a comment, as on github.com. A comment hidden on GitHub offers none.
    public static func applicable(in threads: [PullRequestDetail.ReviewThread]) -> [ReviewSuggestion] {
        threads.flatMap { thread -> [ReviewSuggestion] in
            guard !thread.isResolved, !thread.isOutdated, thread.side == "RIGHT", (thread.startSide ?? "RIGHT") == "RIGHT",
                  let end = thread.line, (thread.startLine ?? end) <= end, (thread.startLine ?? end) >= 1 else { return [] }
            return thread.comments.filter { !$0.isMinimized }.compactMap { comment in
                replacement(in: comment.body).map { replacement in
                    ReviewSuggestion(
                        id: comment.id, threadID: thread.id, path: thread.path, lines: (thread.startLine ?? end)...end,
                        replacement: replacement, author: comment.author, copilotSeverity: comment.copilotSeverity,
                        canResolveThread: thread.viewerCanResolve
                    )
                }
            }
        }
    }

    /// The lines of a comment's one `suggestion` block, fenced by three or more backticks or tildes; nil without exactly one.
    /// As in CommonMark, other fenced blocks are skipped whole (a `suggestion` fence inside one is only an example), and
    /// a block's lines lose as many leading spaces as its opening fence has.
    static func replacement(in body: String) -> [String]? {
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [[String]] = []
        var open: (fence: String, indent: Int, isSuggestion: Bool, lines: [String])?
        for line in lines {
            let indent = line.prefix { $0 == " " }.count
            // A fence may have up to three spaces of indent; more makes it indented code.
            let start = indent <= 3 ? Self.fence(of: String(line.dropFirst(indent))) : nil
            if var block = open {
                if let start, start.fence.first == block.fence.first, start.fence.count >= block.fence.count,
                   start.rest.allSatisfy(\.isWhitespace) {
                    if block.isSuggestion {
                        blocks.append(block.lines)
                    }
                    open = nil
                } else if block.isSuggestion {
                    block.lines.append(String(line.dropFirst(min(indent, block.indent))))
                    open = block
                }
            } else if let start, !(start.fence.first == "`" && start.rest.contains("`")) {
                // A backtick fence's info string can't hold a backtick: that line is inline code.
                open = (String(start.fence), indent, start.rest.trimmingCharacters(in: .whitespaces) == "suggestion", [])
            }
        }
        // A suggestion block left open isn't one GitHub would apply.
        if open?.isSuggestion == true {
            return nil
        }
        return blocks.count == 1 ? blocks[0] : nil
    }

    /// The run of three or more backticks or tildes a line starts with, and what follows it.
    private static func fence(of line: String) -> (fence: Substring, rest: Substring)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let run = line.prefix { $0 == first }
        return run.count >= 3 ? (run, line[run.endIndex...]) : nil
    }

    public enum ApplyError: LocalizedError, Equatable {
        case unreadable(String)
        case overlap(String)
        case changed(String)
        /// Someone pushed to the branch after the pull request loaded.
        case branchMoved(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable(let path):
                "\(path) can't be committed here without changing more than its suggested lines: it's binary, executable, a link, not UTF-8, or over 512,000 bytes. Untick its suggestions, or apply them on GitHub."
            case .overlap(let path):
                "Two of the chosen suggestions change the same lines of \(path). Apply one, then the other."
            case .changed(let path):
                "\(path) no longer has the lines a suggestion changes, so nothing was committed. The pull request is reloaded: check the suggestions, then commit again."
            case .branchMoved(let branch):
                "Someone pushed to \(branch) after this pull request loaded, so nothing was committed. The pull request is reloaded: check the suggestions, then commit again."
            }
        }
    }

    /// The new text of each file the suggestions change. Each file's suggestions are applied from its end up, so earlier
    /// line numbers hold. A line's ending belongs to it: new lines take the replaced lines' (`\r\n` or `\n`), the last
    /// one the last replaced line's own, which is none at the end of a file without a final newline.
    public static func apply(_ suggestions: [ReviewSuggestion], to texts: [String: String]) throws -> [String: String] {
        var result: [String: String] = [:]
        for (path, changes) in Dictionary(grouping: suggestions, by: \.path) {
            guard let text = texts[path] else { throw ApplyError.unreadable(path) }
            var lines = Self.lines(text)
            let ordered = changes.sorted { $0.lines.lowerBound > $1.lines.lowerBound }
            for (lower, upper) in zip(ordered.dropFirst(), ordered) where lower.lines.overlaps(upper.lines) {
                throw ApplyError.overlap(path)
            }
            for change in ordered {
                guard change.lines.upperBound <= lines.count else { throw ApplyError.changed(path) }
                let range = (change.lines.lowerBound - 1)...(change.lines.upperBound - 1)
                let style = lines[range.lowerBound].ending.isEmpty ? (lines.first { !$0.ending.isEmpty }?.ending ?? "\n") : lines[range.lowerBound].ending
                let last = lines[range.upperBound].ending
                let replacement = change.replacement.enumerated().map { index, text in
                    (text: text, ending: index == change.replacement.count - 1 ? last : style)
                }
                lines.replaceSubrange(range, with: replacement)
            }
            result[path] = lines.map { $0.text + $0.ending }.joined()
        }
        return result
    }

    /// A text's lines and their endings: `\r\n`, `\n`, or none for a last line without a newline.
    static func lines(_ text: String) -> [(text: String, ending: String)] {
        // Foundation splits on the "\n" code unit, which leaves a "\r\n" line's "\r" with it; Swift's `Character` wouldn't.
        let pieces = text.components(separatedBy: "\n")
        var lines: [(text: String, ending: String)] = pieces.dropLast().map { piece in
            piece.hasSuffix("\r") ? (String(piece.dropLast()), "\r\n") : (piece, "\n")
        }
        if let last = pieces.last, !last.isEmpty {
            lines.append((last, ""))
        }
        return lines
    }
}
