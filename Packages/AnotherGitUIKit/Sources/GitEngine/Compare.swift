import Foundation

/// Two refs compared: what each has that the other doesn't, and the files changed since they diverged.
public struct Comparison: Sendable, Equatable {
    /// Commits in the head that the base doesn't have, and the other way round.
    public var ahead: Int
    public var behind: Int
    /// Newest first, up to the limit.
    public var aheadCommits: [Commit]
    public var behindCommits: [Commit]
    /// From the merge base to the head: what merging the head would bring in (`base...head`).
    public var files: [ChangedFile]
    public var isPatchTooLarge: Bool
    /// False when the two histories share no commit.
    public var hasMergeBase: Bool

    public init(ahead: Int, behind: Int, aheadCommits: [Commit], behindCommits: [Commit], files: [ChangedFile], isPatchTooLarge: Bool = false, hasMergeBase: Bool = true) {
        self.ahead = ahead
        self.behind = behind
        self.aheadCommits = aheadCommits
        self.behindCommits = behindCommits
        self.files = files
        self.isPatchTooLarge = isPatchTooLarge
        self.hasMergeBase = hasMergeBase
    }
}

extension Ref {
    /// The full name, which can't be mistaken for an option or a path.
    public var fullName: String {
        switch kind {
        case .branch: "refs/heads/\(name)"
        case .remoteBranch: "refs/remotes/\(name)"
        case .tag: "refs/tags/\(name)"
        case .head: "HEAD"
        }
    }
}

extension Git {
    /// Branches, remote branches and tags to compare, most recently committed first; the checked-out branch is marked.
    public func refs(in repository: Repository) async throws -> [Ref] {
        let output = try await run(["for-each-ref", "--sort=-committerdate", "--format=%(refname)%00%(HEAD)", "refs/heads", "refs/remotes", "refs/tags"], in: repository)
        return output.stdoutText.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let isHead = parts[1] == "*"
            return Ref.parse(isHead ? "HEAD -> \(parts[0])" : String(parts[0])).first
        }
    }

    /// The remote's default branch (`origin/HEAD`, which clones set), else a local `main` or `master`.
    public func defaultBranch(in repository: Repository, among refs: [Ref]) async -> Ref? {
        let name = (try? await run(["symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD"], in: repository, allowedExits: [1]).stdoutText)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let remote = refs.first(where: { $0.kind == .remoteBranch && $0.name == name }) {
            return remote
        }
        return refs.first { $0.kind == .branch && ($0.name == "main" || $0.name == "master") }
    }

    /// Compares `head` with `base`. The lists stop at `limit` commits each; the counts don't.
    public func compare(_ base: Ref, _ head: Ref, in repository: Repository, limit: Int = Git.pageSize, patchLimit: Int = Git.patchLimit) async throws -> Comparison {
        let (base, head) = (base.fullName, head.fullName)
        async let counts = run(["rev-list", "--left-right", "--count", "\(base)...\(head)", "--"], in: repository).stdoutText
        async let ahead = run(["log", "-z", "--decorate=full", "--format=\(Self.commitFormat)", "-n", String(limit), "\(base)..\(head)", "--"], in: repository).stdout
        async let behind = run(["log", "-z", "--decorate=full", "--format=\(Self.commitFormat)", "-n", String(limit), "\(head)..\(base)", "--"], in: repository).stdout
        // Exit 1: the two histories share no commit.
        async let mergeBase = run(["merge-base", base, head], in: repository, allowedExits: [1]).stdoutText

        let numbers = try await counts.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        let forkPoint = try await mergeBase.trimmingCharacters(in: .whitespacesAndNewlines)
        var diff: (files: [ChangedFile], isPatchTooLarge: Bool) = ([], false)
        if !forkPoint.isEmpty {
            diff = try await changes([forkPoint, head], in: repository, patchLimit: patchLimit)
        }
        return Comparison(
            ahead: numbers.count == 2 ? numbers[1] : 0,
            behind: numbers.first ?? 0,
            aheadCommits: Self.parseLog(try await ahead),
            behindCommits: Self.parseLog(try await behind),
            files: diff.files,
            isPatchTooLarge: diff.isPatchTooLarge,
            hasMergeBase: !forkPoint.isEmpty
        )
    }
}
