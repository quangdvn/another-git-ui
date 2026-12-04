import Foundation

/// A commit on the head's first-parent line that the base lacks (M8's release notes): a squash-merged pull request,
/// a merge of one, or a commit made on the line itself.
public struct ReleaseCommit: Sendable, Equatable {
    public var id: String
    public var isMerge: Bool
    /// Who wrote it; for a merge, who wrote the branch it merged, not who merged it.
    public var author: String
    public var subject: String
    public var body: String
    /// A merge of the base into the head, such as main merged into a topic branch, which brings nothing new.
    public var mergesBase: Bool

    public init(id: String, isMerge: Bool = false, author: String, subject: String, body: String = "", mergesBase: Bool = false) {
        self.id = id
        self.isMerge = isMerge
        self.author = author
        self.subject = subject
        self.body = body
        self.mergesBase = mergesBase
    }
}

extension Git {
    /// The head's first-parent commits the base lacks, newest first, up to `limit`; `isTruncated` when there were
    /// more. The first-parent line has each pull request once: its squash commit, or the merge of its branch. A
    /// merge is credited to its branch's author, and one whose branch the base already has is marked: two more git
    /// calls, for all the merges at once.
    public func releaseCommits(base: Ref, head: Ref, in repository: Repository, limit: Int = 2_000) async throws -> (commits: [ReleaseCommit], isTruncated: Bool) {
        // Each record starts at 0x1E; a message can't hold a NUL.
        let output = try await run(["log", "--first-parent", "-n", String(limit + 1), "--format=%x1e%H%x00%P%x00%aN%x00%s%x00%b",
                                    "--end-of-options", "\(base.fullName)..\(head.fullName)", "--"], in: repository, timeout: .seconds(60)).stdout
        var merged: [String: String] = [:]
        var commits = output.split(separator: 0x1E).compactMap { record -> ReleaseCommit? in
            let fields = record.split(separator: 0, maxSplits: 4, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count == 5 else { return nil }
            let parents = fields[1].split(separator: " ").map(String.init)
            if parents.count > 1, Self.isObjectID(parents[1]) {
                merged[fields[0]] = parents[1]
            }
            return ReleaseCommit(id: fields[0], isMerge: parents.count > 1, author: fields[2], subject: fields[3],
                                 body: fields[4].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let isTruncated = commits.count > limit
        commits = Array(commits.prefix(limit))
        let branches = Array(Set(commits.compactMap { merged[$0.id] }))
        if !branches.isEmpty {
            // The merged branches' authors, and which of their tips the base lacks.
            async let authors = run(["log", "--no-walk=unsorted", "--format=%H%x00%aN", "--end-of-options"] + branches + ["--"], in: repository, timeout: .seconds(60))
            async let lacked = run(["rev-list", "^\(base.fullName)"] + branches + ["--"], in: repository, timeout: .seconds(60))
            let names = Dictionary(try await authors.stdoutText.split(separator: "\n").compactMap { line -> (String, String)? in
                let fields = line.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false)
                return fields.count == 2 ? (String(fields[0]), String(fields[1])) : nil
            }) { first, _ in first }
            let new = Set(try await lacked.stdoutText.split(separator: "\n").map(String.init))
            for index in commits.indices {
                guard let branch = merged[commits[index].id] else { continue }
                commits[index].author = names[branch] ?? commits[index].author
                commits[index].mergesBase = !new.contains(branch)
            }
        }
        return (commits, isTruncated)
    }
}
