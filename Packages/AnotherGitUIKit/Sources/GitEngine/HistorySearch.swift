import Foundation

/// A history search as typed (M8): plain words search messages, and qualifiers narrow it. Every part must match, and
/// none minds case.
public struct HistoryQuery: Sendable, Hashable {
    /// `change:text` finds commits that add or remove the text (`-S`); `change:/regex/` ones whose added or removed lines
    /// match (`-G`).
    public enum Change: Sendable, Hashable {
        case text(String)
        case pattern(String)
    }

    /// Plain words and `message:` values: each must be in the message.
    public var words: [String]
    /// `author:` values: any of them.
    public var authors: [String]
    /// `file:` paths, or globs with `*`, `?` or `[`: any of them.
    public var files: [String]
    /// `after:` and `before:`, as git reads dates: `2024-01-31`, `2 weeks ago`.
    public var after: String?
    public var before: String?
    public var change: Change?

    public init(words: [String] = [], authors: [String] = [], files: [String] = [], after: String? = nil, before: String? = nil, change: Change? = nil) {
        self.words = words
        self.authors = authors
        self.files = files
        self.after = after
        self.before = before
        self.change = change
    }

    static let qualifiers = ["message", "author", "file", "after", "before", "change"]

    /// Words split at spaces outside double quotes. `name:value` is a qualifier when `name` is one of the six;
    /// anything else, `"author:x"` in quotes included, is a word.
    public init(parsing text: String) {
        self.init()
        for token in Self.tokens(text) {
            if let colon = token.firstIndex(of: ":"), Self.qualifiers.contains(token[..<colon].lowercased()) {
                let value = Self.unquoted(token[token.index(after: colon)...])
                guard !value.isEmpty else { continue }
                switch token[..<colon].lowercased() {
                case "message": words.append(value)
                case "author": authors.append(value)
                case "file": files.append(value)
                case "after": after = value
                case "before": before = value
                default:
                    change = value.count > 2 && value.hasPrefix("/") && value.hasSuffix("/") ? .pattern(String(value.dropFirst().dropLast())) : .text(value)
                }
            } else {
                let word = Self.unquoted(token[...])
                if !word.isEmpty {
                    words.append(word)
                }
            }
        }
    }

    public var isEmpty: Bool {
        words.isEmpty && authors.isEmpty && files.isEmpty && after == nil && before == nil && change == nil
    }

    /// The query written out again, as the field shows it.
    public var text: String {
        var parts = words.map { word in
            let quoted = Self.quoted(word)
            // A word that reads as a qualifier keeps its quotes.
            return quoted == word && word.contains(":") ? "\"\(word)\"" : quoted
        }
        parts += authors.map { "author:\(Self.quoted($0))" }
        parts += files.map { "file:\(Self.quoted($0))" }
        if let after { parts.append("after:\(Self.quoted(after))") }
        if let before { parts.append("before:\(Self.quoted(before))") }
        switch change {
        case .text(let text): parts.append("change:\(Self.quoted(text))")
        case .pattern(let pattern): parts.append("change:\(Self.quoted("/\(pattern)/"))")
        case nil: break
        }
        return parts.joined(separator: " ")
    }

    /// The parts it uses, for logs, which never hold what was searched for.
    public var kinds: [String] {
        var kinds: [String] = []
        if !words.isEmpty { kinds.append("message") }
        if !authors.isEmpty { kinds.append("author") }
        if !files.isEmpty { kinds.append("file") }
        if after != nil { kinds.append("after") }
        if before != nil { kinds.append("before") }
        switch change {
        case .text: kinds.append("change")
        case .pattern: kinds.append("change-regex")
        case nil: break
        }
        return kinds
    }

    private static func tokens(_ text: String) -> [Substring] {
        var tokens: [Substring] = []
        var start: String.Index?
        var isQuoted = false
        for index in text.indices {
            let character = text[index]
            if character == "\"" {
                isQuoted.toggle()
            }
            if character.isWhitespace && !isQuoted {
                if let begin = start {
                    tokens.append(text[begin..<index])
                    start = nil
                }
            } else if start == nil {
                start = index
            }
        }
        if let start {
            tokens.append(text[start...])
        }
        return tokens
    }

    private static func unquoted(_ text: Substring) -> String {
        text.filter { $0 != "\"" }
    }

    private static func quoted(_ value: String) -> String {
        value.contains(where: \.isWhitespace) ? "\"\(value)\"" : value
    }
}

/// Commit dates a search covers, both ends included; nil is open-ended. In seconds since 1970, as git stores them.
public struct SearchWindow: Sendable, Hashable {
    public var since: Int64?
    public var until: Int64?

    public init(since: Int64? = nil, until: Int64? = nil) {
        self.since = since
        self.until = until
    }
}

/// What a running search reports: a commit found in one part of the history, or a part finished.
public enum SearchEvent: Sendable, Equatable {
    case found(Commit, part: Int)
    case finished(part: Int)
}

extension Git {
    /// The most commits a search returns from each part of the history.
    public static let searchLimit = 1_000

    /// Splits `walk`'s commits by commit date into `parts` windows, newest first, for a search whose diffs git works
    /// out on one core (`change:`). A short history stays whole. The dates are streamed: with its IDs, the list is
    /// 52 bytes a commit (76 with SHA-256), more than a whole output may hold for a history as long as Linux's.
    public func searchWindows(_ walk: [String], parts: Int, in repository: Repository) async throws -> [SearchWindow] {
        var dates: [Int64] = []
        for try await line in records(["rev-list", "--timestamp"] + walk, in: repository, separator: 0x0A, timeout: .seconds(300)) {
            if let date = Self.leadingNumber(line) {
                dates.append(date)
            }
        }
        return Self.windows(dates.sorted(), parts: parts)
    }

    /// The digits a line starts with, up to its first space: `rev-list --timestamp`'s date.
    static func leadingNumber(_ line: Data) -> Int64? {
        var value: Int64 = 0
        var digits = 0
        for byte in line {
            if byte == 0x20 {
                break
            }
            guard (0x30...0x39).contains(byte), digits < 18 else { return nil }
            value = value * 10 + Int64(byte - 0x30)
            digits += 1
        }
        return digits > 0 ? value : nil
    }

    /// The time git reads a `before:` as (`--until`), from git itself: `rev-parse --until=<text>` prints
    /// `--min-age=<seconds>`.
    func untilDate(_ text: String, in repository: Repository) async throws -> Int64? {
        let output = try await run(["rev-parse", "--until=\(text)"], in: repository).stdoutText
        let line = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("--min-age=") else { return nil }
        return Int64(line.dropFirst("--min-age=".count))
    }

    /// `parts` windows of the sorted `dates`, newest first. A newer commit costs more to diff, as the tree grows: on
    /// git/git, of eight windows with as many commits each, the newest took three times as long as the oldest. So a
    /// commit weighs from 1 (the oldest) to 3 (the newest), and each window gets about as much weight. A window that
    /// would be empty because many commits share a second is left out.
    static func windows(_ dates: [Int64], parts: Int) -> [SearchWindow] {
        guard parts > 1, dates.count >= 2_000 else { return [SearchWindow()] }
        // The weight up to a share x of the commits, oldest first, is x + x², of 2 in all.
        let cuts = (1..<parts).map { part in
            let share = (sqrt(1 + 8 * Double(part) / Double(parts)) - 1) / 2
            return dates[min(dates.count - 1, Int(Double(dates.count) * share))]
        }
        var windows: [SearchWindow] = []
        for part in 0..<parts {
            let since = part == 0 ? nil : cuts[part - 1]
            let until = part == parts - 1 ? nil : cuts[part] - 1
            if let since, let until, until < since {
                continue
            }
            windows.append(SearchWindow(since: since, until: until))
        }
        return windows.reversed()
    }

    /// `git log` for one part of a search. A window filters by date without stopping the walk
    /// (`--since-as-filter`), so a commit dated before its parents can't hide them. Its end and `before:` set the same
    /// bound in git, where the last one given wins, so a window with an end gets the earlier of the two: `before`,
    /// `before:` as git reads it.
    static func searchArguments(_ query: HistoryQuery, window: SearchWindow, walk: [String], limit: Int, before: Int64? = nil) -> [String] {
        var arguments = ["log", "-z", "--decorate=full", "--format=\(commitFormat)", "-i"]
        if !query.words.isEmpty || !query.authors.isEmpty {
            arguments.append("--fixed-strings")
        }
        if query.words.count > 1 {
            arguments.append("--all-match")
        }
        arguments += query.words.map { "--grep=\($0)" }
        if !query.authors.isEmpty {
            arguments.append("--use-mailmap")
            arguments += query.authors.map { "--author=\($0)" }
        }
        if let after = query.after {
            arguments.append("--since=\(after)")
        }
        if let before = query.before, window.until == nil {
            arguments.append("--until=\(before)")
        }
        switch query.change {
        case .text(let text): arguments += ["-S\(text)", "--no-textconv"]
        case .pattern(let pattern): arguments += ["-G\(pattern)", "--no-textconv"]
        case nil: break
        }
        if let since = window.since {
            arguments.append("--since-as-filter=@\(since)")
        }
        if let until = window.until {
            arguments.append("--min-age=\(min(until, before ?? .max))")
        }
        arguments += ["-n", String(limit)]
        return arguments + walk + pathspecs(query.files)
    }

    /// A path is matched as it's written (`:(literal)`), which keeps the commit-graph's path filters in use; one with
    /// `*`, `?` or `[` is a glob (`:(glob)`), where `**/` crosses folders.
    static func pathspecs(_ files: [String]) -> [String] {
        files.compactMap { file in
            let path = String(file.drop { $0 == "/" })
            guard !path.isEmpty else { return nil }
            return path.contains(where: { "*?[".contains($0) }) ? ":(glob)\(path)" : ":(literal)\(path)"
        }
    }

    /// Commits that match `query` in `walk` (ending with `--`), newest first within each window, the windows newest
    /// first; their parts run at once. Ending the iteration stops git.
    public func search(_ query: HistoryQuery, walk: [String], windows: [SearchWindow] = [SearchWindow()], limit: Int = Git.searchLimit,
                       in repository: Repository) -> AsyncThrowingStream<SearchEvent, any Error> {
        let parts = windows.isEmpty ? [SearchWindow()] : windows
        return AsyncThrowingStream { continuation in
            let task = Task {
                let before: Int64?
                do {
                    before = if let text = query.before, parts.contains(where: { $0.until != nil }) { try await untilDate(text, in: repository) } else { nil }
                } catch {
                    continuation.finish(throwing: error)
                    return
                }
                let failure: (any Error)? = await withTaskGroup(of: (any Error)?.self) { group in
                    for (part, window) in parts.enumerated() {
                        // A window that starts after `before:` has nothing to find.
                        if let before, let since = window.since, since > before {
                            continuation.yield(.finished(part: part))
                            continue
                        }
                        group.addTask {
                            do {
                                var fields: [String] = []
                                let arguments = Self.searchArguments(query, window: window, walk: walk, limit: limit, before: before)
                                for try await record in records(arguments, in: repository, separator: 0, timeout: .seconds(600)) {
                                    fields.append(String(decoding: record, as: UTF8.self))
                                    if fields.count == 7 {
                                        if let commit = Commit(fields: fields[...]) {
                                            continuation.yield(.found(commit, part: part))
                                        }
                                        fields.removeAll(keepingCapacity: true)
                                    }
                                }
                                // Stopped because another window failed, or the search was dropped: it didn't finish.
                                try Task.checkCancellation()
                                continuation.yield(.finished(part: part))
                                return nil
                            } catch {
                                return error
                            }
                        }
                    }
                    for await error in group {
                        if let error {
                            group.cancelAll()
                            return error
                        }
                    }
                    return nil
                }
                continuation.finish(throwing: failure)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
