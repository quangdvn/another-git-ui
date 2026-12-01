import Foundation

/// The commit that last changed some lines of a file.
public struct BlameCommit: Sendable, Equatable, Identifiable {
    public var id: String
    public var authorName: String
    public var authorEmail: String
    public var authorDate: Date
    /// When the commit entered the history; ages rank by this.
    public var committerDate: Date
    public var summary: String

    public init(id: String, authorName: String, authorEmail: String, authorDate: Date, committerDate: Date, summary: String) {
        self.id = id
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.authorDate = authorDate
        self.committerDate = committerDate
        self.summary = summary
    }
}

/// Consecutive lines that one commit last changed. Lines count from 1.
public struct BlameRun: Sendable, Equatable {
    public var commit: BlameCommit
    public var lines: Range<Int>
    /// The file's path in that commit, which differs from today's if the file was renamed since.
    public var path: String

    public init(commit: BlameCommit, lines: Range<Int>, path: String) {
        self.commit = commit
        self.lines = lines
        self.path = path
    }
}

extension Git {
    /// Files past this size aren't blamed.
    public static let blameFileLimit = 4 * 1024 * 1024

    /// The file's text at `revision`, line by line without line endings, read raw (`cat-file` applies no filters).
    public func lines(of path: String, at revision: String, in repository: Repository) async throws -> [String] {
        let data = try await run(["cat-file", "blob", "\(revision):\(path)"], in: repository, outputLimit: Self.blameFileLimit).stdout
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false).map { line in
            String(decoding: line.last == 0x0D ? line.dropLast() : line, as: UTF8.self)
        }
        if lines.last == "" {
            lines.removeLast()
        }
        return lines
    }

    /// Blame as git finds it (`--incremental`, in no particular order), so the gutter can fill in while git works.
    /// `-M -C` credit moved and copied lines to the commits that wrote them.
    public func blame(_ path: String, at revision: String, in repository: Repository) -> AsyncThrowingStream<BlameRun, any Error> {
        let lines = stream(["blame", "--incremental", "-M", "-C", revision, "--", path], in: repository, timeout: .seconds(120))
        return AsyncThrowingStream { continuation in
            let task = Task {
                var parser = BlameParser()
                do {
                    for try await line in lines {
                        if let run = parser.consume(line) {
                            continuation.yield(run)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Ages from 1 (oldest) to 10 (newest), by where each commit's time ranks among the file's commits, like GitHub's blame.
    public static func ageLevels(_ commits: [BlameCommit]) -> [String: Int] {
        let times = Set(commits.map(\.committerDate)).sorted()
        let rank = Dictionary(uniqueKeysWithValues: times.enumerated().map { ($1, $0) })
        var levels: [String: Int] = [:]
        for commit in commits {
            levels[commit.id] = times.count > 1 ? 1 + 9 * (rank[commit.committerDate] ?? 0) / (times.count - 1) : 10
        }
        return levels
    }
}

/// Reads `blame --incremental`: a `<id> <original line> <final line> <count>` header, the commit's details the first
/// time it appears, and a `filename` line that ends each entry.
struct BlameParser {
    private var commits: [String: BlameCommit] = [:]
    private var header: (id: String, line: Int, count: Int)?
    private var fields: [String: String] = [:]

    mutating func consume(_ line: String) -> BlameRun? {
        guard let header else {
            let parts = line.split(separator: " ")
            if parts.count == 4, let start = Int(parts[2]), let count = Int(parts[3]) {
                self.header = (String(parts[0]), start, count)
                fields = [:]
            }
            return nil
        }
        guard let space = line.firstIndex(of: " ") else { return nil }
        let key = String(line[..<space])
        let value = String(line[line.index(after: space)...])
        guard key == "filename" else {
            fields[key] = value
            return nil
        }
        self.header = nil
        let commit = commits[header.id] ?? BlameCommit(
            id: header.id,
            authorName: fields["author"] ?? "",
            authorEmail: fields["author-mail"]?.trimmingCharacters(in: CharacterSet(charactersIn: "<>")) ?? "",
            authorDate: Date(timeIntervalSince1970: TimeInterval(fields["author-time"] ?? "") ?? 0),
            committerDate: Date(timeIntervalSince1970: TimeInterval(fields["committer-time"] ?? "") ?? 0),
            summary: fields["summary"] ?? ""
        )
        commits[header.id] = commit
        return BlameRun(commit: commit, lines: header.line..<(header.line + header.count), path: value)
    }
}
