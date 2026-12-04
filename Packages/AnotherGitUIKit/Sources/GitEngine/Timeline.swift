import Foundation

/// A commit on a timeline (M8): who wrote it, when, and how much it changed.
public struct TimelineCommit: Sendable, Equatable, Identifiable {
    public var id: String
    /// As the repository's `.mailmap` gives them.
    public var authorName: String
    public var authorEmail: String
    public var date: Date
    public var subject: String
    /// Against the first parent.
    public var size: ChangeSize

    public init(id: String, authorName: String, authorEmail: String, date: Date, subject: String, size: ChangeSize) {
        self.id = id
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.date = date
        self.subject = subject
        self.size = size
    }
}

extension Git {
    /// The newest `limit` commits from `revision` back, each with its change size, and whether there were more. With
    /// `path`, the commits that changed that file, across renames (`--follow`); merges, which don't, are left out, as
    /// in its history. On git/git (2026-12-04): HEAD's newest 2,000 commits in 1.2–1.7 s, and builtin/log.c's 1,046 in
    /// 1.0–1.6 s. An unborn HEAD has none, while a commit's revision still has its own.
    public func timeline(_ repository: Repository, path: String? = nil, from revision: String = "HEAD", limit: Int) async throws -> (commits: [TimelineCommit], isTruncated: Bool) {
        if revision == "HEAD" {
            let head = try await run(["rev-parse", "-q", "--verify", "HEAD"], in: repository, allowedExits: [1]).stdoutText
            guard !head.isEmpty else { return ([], false) }
        }
        var arguments = ["log", "--use-mailmap", "--numstat", "-z", "--format=%x1e%H%x00%aN%x00%aE%x00%at%x00%s", "-n", String(limit + 1)]
        arguments += path == nil ? ["--diff-merges=first-parent"] : ["--follow"]
        arguments += [revision, "--"] + (path.map { [$0] } ?? [])
        let output = try await run(arguments, in: repository, timeout: .seconds(120))
        let commits = Self.parseTimeline(output.stdout).filter { path == nil || $0.size.files > 0 }
        return (Array(commits.prefix(limit)), commits.count > limit)
    }

    /// Per commit: 0x1E, its five fields NUL-separated, then its `--numstat -z` entries.
    static func parseTimeline(_ data: Data) -> [TimelineCommit] {
        data.split(separator: 0x1E).compactMap { record in
            let fields = record.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count >= 5, !fields[0].isEmpty, let seconds = TimeInterval(fields[3]) else { return nil }
            return TimelineCommit(id: fields[0], authorName: fields[1], authorEmail: fields[2], date: Date(timeIntervalSince1970: seconds),
                                  subject: fields[4], size: changeSize(fields[5...]))
        }
    }
}
