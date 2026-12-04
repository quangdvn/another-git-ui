import Foundation

/// A working tree of a repository, from `git worktree list`.
public struct Worktree: Sendable, Equatable, Identifiable {
    public var path: String
    public var head: String
    /// The checked-out branch, or nil when the worktree is detached.
    public var branch: String?
    /// A bare repository's own entry: it has no files and no HEAD of its own (`head` is empty).
    public var isBare: Bool

    public init(path: String, head: String, branch: String? = nil, isBare: Bool = false) {
        self.path = path
        self.head = head
        self.branch = branch
        self.isBare = isBare
    }

    public var id: String { path }
}

/// The commands below change a repository. Run them only after the user asks, behind a confirmation that names them.
extension Git {
    /// Fetches a pull request's head from `remote` (`pull/<n>/head`, which creates no branch or tag) and returns its commit.
    public func fetchPullRequest(_ number: Int, from remote: String, in repository: Repository) async throws -> String {
        _ = try await run(["fetch", "--no-tags", "--quiet", remote, "pull/\(number)/head"], in: repository, timeout: .seconds(300))
        return try await run(["rev-parse", "--verify", "--quiet", "FETCH_HEAD^{commit}"], in: repository).stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Adds a detached worktree at `directory` on `commit`, or, if the app made one there before, moves it to `commit`.
    public func checkOutWorktree(at directory: String, commit: String, in repository: Repository) async throws {
        if try await worktrees(in: repository).contains(where: { $0.path == Self.resolved(directory) }) {
            _ = try await run(["checkout", "--detach", "--quiet", commit, "--"], in: Repository(path: directory))
        } else {
            _ = try await run(["worktree", "add", "--detach", "--quiet", directory, commit], in: repository, timeout: .seconds(300))
        }
    }

    public func worktrees(in repository: Repository) async throws -> [Worktree] {
        // Records are NUL-separated lines (`worktree <path>`, `HEAD <id>`, `branch <ref>` or `detached`), ended by an empty one.
        // A bare repository's own record has `bare` instead of a HEAD.
        let fields = try await run(["worktree", "list", "--porcelain", "-z"], in: repository).stdout
            .split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var worktrees: [Worktree] = []
        var current: Worktree?
        for field in fields {
            if field.isEmpty {
                if let current {
                    worktrees.append(current)
                }
                current = nil
            } else if field.hasPrefix("worktree ") {
                current = Worktree(path: String(field.dropFirst("worktree ".count)), head: "")
            } else if field.hasPrefix("HEAD ") {
                current?.head = String(field.dropFirst("HEAD ".count))
            } else if field.hasPrefix("branch refs/heads/") {
                current?.branch = String(field.dropFirst("branch refs/heads/".count))
            } else if field == "bare" {
                current?.isBare = true
            }
        }
        return worktrees
    }

    /// Removes the worktree and its folder, uncommitted changes included (`--force`).
    public func removeWorktree(at path: String, in repository: Repository) async throws {
        _ = try await run(["worktree", "remove", "--force", path], in: repository)
    }

    /// Whether git can read the history from a commit-graph file instead of walking every commit.
    public func hasCommitGraph(_ repository: Repository) async throws -> Bool {
        let output = try await run(["rev-parse", "--git-path", "objects/info"], in: repository).stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)
        let directory = output.hasPrefix("/") ? output : (repository.path as NSString).appendingPathComponent(output)
        return FileManager.default.fileExists(atPath: "\(directory)/commit-graph") || FileManager.default.fileExists(atPath: "\(directory)/commit-graphs/commit-graph-chain")
    }

    /// A treeless partial clone (`--filter=tree:0`) has no trees until they're needed.
    public func isTreelessClone(_ repository: Repository) async throws -> Bool {
        let filters = try await run(["config", "--get-regexp", #"^remote\..+\.partialclonefilter$"#], in: repository, allowedExits: [1]).stdoutText
        return filters.split(separator: "\n").contains { $0.hasSuffix(" tree:0") }
    }

    /// Writes a commit-graph so the history loads fast. Changed-path filters speed up file history too, but they need
    /// every tree, which a treeless clone would fetch one by one, so it gets the graph without them.
    public func writeCommitGraph(_ repository: Repository, changedPaths: Bool) async throws {
        _ = try await run(["commit-graph", "write", "--reachable", "--no-progress"] + (changedPaths ? ["--changed-paths"] : []), in: repository, timeout: .seconds(1_800))
    }

    /// The path with symlinks resolved, as `git worktree list` prints it.
    public static func resolved(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
