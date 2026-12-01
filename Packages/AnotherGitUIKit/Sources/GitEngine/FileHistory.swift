import Diff
import Foundation

/// A commit in a file's history, with the file as it was in that commit: renames change its path.
public struct FileRevision: Sendable, Identifiable, Equatable {
    public var commit: Commit
    public var change: ChangedFile

    public init(commit: Commit, change: ChangedFile) {
        self.commit = commit
        self.change = change
    }

    public var id: String { commit.id }
}

/// A commit that changed some tracked lines, with the hunks that show how.
public struct LineRevision: Sendable, Identifiable, Equatable {
    public var commit: Commit
    public var hunks: [DiffHunk]

    public init(commit: Commit, hunks: [DiffHunk]) {
        self.commit = commit
        self.hunks = hunks
    }

    public var id: String { commit.id }
}

extension Git {
    /// The commits that changed `path`, newest first, from `revision` back. `--follow` tracks the file across renames.
    public func fileHistory(of path: String, in repository: Repository, from revision: String = "HEAD", skip: Int = 0, limit: Int = Git.pageSize) async throws -> [FileRevision] {
        let output = try await run([
            "log", "--follow", "-z", "--name-status", "-M", "--decorate=full",
            "--format=%x1e\(Self.commitFormat)", "-n", String(limit), "--skip=\(skip)", revision, "--", path,
        ], in: repository)
        return Self.parseFileHistory(output.stdout)
    }

    /// The commits that changed lines `lines` of `path` as it is at `revision`, newest first, each with the hunks for
    /// those lines. `-L` reads every commit back to the lines' origin, so it stops after `limit` commits.
    public func lineHistory(of path: String, lines: ClosedRange<Int>, in repository: Repository, from revision: String = "HEAD", limit: Int = 200) async throws -> [LineRevision] {
        let output = try await run([
            "log", "-L", "\(lines.lowerBound),\(lines.upperBound):\(path)", "--no-ext-diff", "--no-textconv", "--decorate=full",
            "--format=%x1e\(Self.commitFormat)%x00", "-n", String(limit), revision, "--",
        ], in: repository)
        return Self.parseLineHistory(output.stdout)
    }

    /// Each commit starts with 0x1E, then its seven fields, the `-z` terminator and a newline, then `--name-status` as
    /// NUL-separated status and path(s). A commit without a status (a merge) is left out.
    static func parseFileHistory(_ data: Data) -> [FileRevision] {
        data.split(separator: 0x1E).compactMap { chunk in
            let fields = chunk.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count > 8, let commit = Commit(fields: fields[0..<7]) else { return nil }
            var names = Array(fields[7...])
            names[0] = names[0].trimmingCharacters(in: .newlines)
            guard let change = parseNameStatus(Data(names.joined(separator: "\0").utf8)).first else { return nil }
            return FileRevision(commit: commit, change: change)
        }
    }

    /// Each commit starts with 0x1E, then its seven fields, each ended by NUL, then the patch for the tracked lines.
    static func parseLineHistory(_ data: Data) -> [LineRevision] {
        data.split(separator: 0x1E).compactMap { chunk in
            var fields: [String] = []
            var rest = chunk[...]
            for _ in 0..<7 {
                guard let end = rest.firstIndex(of: 0) else { return nil }
                fields.append(String(decoding: rest[rest.startIndex..<end], as: UTF8.self))
                rest = rest[rest.index(after: end)...]
            }
            guard let commit = Commit(fields: fields[...]) else { return nil }
            return LineRevision(commit: commit, hunks: UnifiedDiff.parse(String(decoding: rest, as: UTF8.self)))
        }
    }
}
