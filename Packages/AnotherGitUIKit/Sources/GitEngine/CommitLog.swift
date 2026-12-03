import Foundation

public struct Commit: Sendable, Hashable, Identifiable {
    /// The full object ID: 40 hex characters for SHA-1, 64 for SHA-256.
    public var id: String
    public var parents: [String]
    public var authorName: String
    public var authorEmail: String
    public var authorDate: Date
    public var refs: [Ref]
    public var subject: String

    public init(id: String, parents: [String], authorName: String, authorEmail: String, authorDate: Date, refs: [Ref], subject: String) {
        self.id = id
        self.parents = parents
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.authorDate = authorDate
        self.refs = refs
        self.subject = subject
    }

    public var shortID: String { String(id.prefix(7)) }

    /// From the seven fields of `Git.commitFormat`.
    init?(fields: ArraySlice<String>) {
        guard fields.count == 7, let id = fields.first, !id.isEmpty else { return nil }
        let field = Array(fields)
        self.init(
            id: id,
            parents: field[1].split(separator: " ").map(String.init),
            authorName: field[2],
            authorEmail: field[3],
            authorDate: Date(timeIntervalSince1970: TimeInterval(field[4]) ?? 0),
            refs: Ref.parse(field[5]),
            subject: field[6]
        )
    }
}

/// A branch, remote branch or tag pointing at a commit, or a detached HEAD.
public struct Ref: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case head
        case branch
        case remoteBranch
        case tag
    }

    public var kind: Kind
    /// `main`, `origin/main`, `v1.0`, or `HEAD`.
    public var name: String
    /// The checked-out branch, or the detached HEAD.
    public var isHead: Bool

    public init(kind: Kind, name: String, isHead: Bool = false) {
        self.kind = kind
        self.name = name
        self.isHead = isHead
    }

    /// Parses `%D` with `--decorate=full`: `HEAD -> refs/heads/main, tag: refs/tags/v1, refs/remotes/origin/main`.
    /// Ref names can't contain spaces, so ", " separates them. `origin/HEAD` and refs outside heads, remotes and tags are left out.
    static func parse(_ decorations: String) -> [Ref] {
        decorations.split(separator: ", ").compactMap { item -> Ref? in
            if item == "HEAD" {
                return Ref(kind: .head, name: "HEAD", isHead: true)
            }
            var name = item
            var isHead = false
            if name.hasPrefix("HEAD -> ") {
                name = name.dropFirst("HEAD -> ".count)
                isHead = true
            }
            if name.hasPrefix("tag: ") {
                name = name.dropFirst("tag: ".count)
            }
            for (prefix, kind) in [("refs/heads/", Kind.branch), ("refs/remotes/", .remoteBranch), ("refs/tags/", .tag)] where name.hasPrefix(prefix) {
                let short = String(name.dropFirst(prefix.count))
                if kind == .remoteBranch, short.hasSuffix("/HEAD") {
                    return nil
                }
                return Ref(kind: kind, name: short, isHead: isHead)
            }
            return nil
        }
    }
}

extension Git {
    public static let pageSize = 500

    /// Seven fields, NUL-separated: ID, parents, author name and email, author time, decorations (`--decorate=full`), subject.
    static let commitFormat = "%H%x00%P%x00%an%x00%ae%x00%at%x00%D%x00%s"

    /// One page of history in topological order (children before their parents) across branches and remote branches,
    /// plus HEAD when it's detached. Tags show up as decorations; walking them too costs ~110 ms more on git/git.
    /// Each page re-runs git with `--skip`, so memory holds only the pages shown. Without a commit-graph, git walks the
    /// whole history before the first commit (~0.8 s on git/git, whatever the page size); with one, a page takes ~80 ms.
    public func log(_ info: RepositoryInfo, skip: Int = 0, limit: Int = Git.pageSize) async throws -> [Commit] {
        try await log(info.repository, includingHead: Self.isDetached(info.head), skip: skip, limit: limit)
    }

    /// The same, before the head is known. `includingHead` must be false for an unborn branch, where `HEAD` names nothing;
    /// with no refs at all, git prints nothing and succeeds.
    public func log(_ repository: Repository, includingHead: Bool = false, skip: Int = 0, limit: Int = Git.pageSize) async throws -> [Commit] {
        try await log(repository, walk: ["--branches", "--remotes"] + (includingHead ? ["HEAD"] : []) + ["--"], skip: skip, limit: limit)
    }

    /// One page of the history `walk` names, such as `walk(_:in:)` gives for a focus (M7); `walk` ends with `--`.
    public func log(_ repository: Repository, walk: [String], skip: Int = 0, limit: Int = Git.pageSize) async throws -> [Commit] {
        let arguments = [
            "log", "--topo-order", "-z", "--decorate=full",
            "--format=\(Self.commitFormat)",
            "-n", String(limit), "--skip=\(skip)",
        ] + walk
        return Self.parseLog(try await run(arguments, in: repository).stdout)
    }

    /// The newest commit by `email` on `remote`'s branches, such as a pushed one GitHub has (BF-20); nil when there's
    /// none. The email is matched whole, ignoring case: `--fixed-strings` keeps `+` and `.` literal, and the angle
    /// brackets keep `123+octo@…` from matching `1234+octo@…`.
    public func newestCommit(byEmail email: String, onRemote remote: String, in repository: Repository) async throws -> String? {
        let output = try await run(["log", "-1", "--format=%H", "--fixed-strings", "--regexp-ignore-case", "--author=<\(email)>", "--remotes=\(remote)", "--"],
                                   in: repository)
        return Self.firstLine(output.stdoutText)
    }

    public static func isDetached(_ head: RepositoryInfo.Head) -> Bool {
        guard case .detached = head else { return false }
        return true
    }

    /// Seven NUL-separated fields per commit, and `-z` ends each commit with another NUL.
    static func parseLog(_ data: Data) -> [Commit] {
        let fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var commits: [Commit] = []
        commits.reserveCapacity(fields.count / 7)
        var index = 0
        while index + 7 <= fields.count {
            if let commit = Commit(fields: fields[index..<index + 7]) {
                commits.append(commit)
            }
            index += 7
        }
        return commits
    }
}
