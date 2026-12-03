import Diff
import Foundation

/// What `git status` says isn't committed (M7): how many files are staged, changed but not staged, untracked or in
/// conflict. A file with staged and unstaged changes counts in both.
public struct WorkingStatus: Sendable, Equatable {
    public var staged: Int
    public var unstaged: Int
    public var untracked: Int
    public var conflicted: Int
    /// Every path the status names, a rename's old path too, so an edit to one of them can reload what's shown.
    public var paths: Set<String>
    /// In git's order; an untracked folder ends with `/` (`--untracked-files=normal`).
    public var untrackedPaths: [String]
    /// The tracked files whose copy in the worktree differs from the staging area, in git's order.
    public var unstagedPaths: [String]
    /// The files in conflict, in git's order.
    public var conflictedPaths: [String]

    public init(staged: Int = 0, unstaged: Int = 0, untracked: Int = 0, conflicted: Int = 0, paths: Set<String> = [], untrackedPaths: [String] = [],
                unstagedPaths: [String] = [], conflictedPaths: [String] = []) {
        self.staged = staged
        self.unstaged = unstaged
        self.untracked = untracked
        self.conflicted = conflicted
        self.paths = paths
        self.untrackedPaths = untrackedPaths
        self.unstagedPaths = unstagedPaths
        self.conflictedPaths = conflictedPaths
    }

    public var isClean: Bool { staged + unstaged + untracked + conflicted == 0 }
}

/// The uncommitted changes themselves: the index against HEAD, the worktree against the index, and the untracked files
/// as added ones.
public struct WorkingChanges: Sendable, Equatable {
    public var staged: [ChangedFile]
    public var unstaged: [ChangedFile]
    public var untracked: [ChangedFile]
    /// A side's patch passed the limit, so its files come without hunks.
    public var isPatchTooLarge: Bool

    public init(staged: [ChangedFile] = [], unstaged: [ChangedFile] = [], untracked: [ChangedFile] = [], isPatchTooLarge: Bool = false) {
        self.staged = staged
        self.unstaged = unstaged
        self.untracked = untracked
        self.isPatchTooLarge = isPatchTooLarge
    }
}

extension Git {
    /// An untracked file's text shows when it's at most this large, and all of them together at most `untrackedTotal`.
    static let untrackedFileLimit = 256 * 1024
    static let untrackedTotal = 4 * 1024 * 1024

    /// `status --porcelain=v2 -z`. With `GIT_OPTIONAL_LOCKS=0` it never takes `index.lock` or rewrites the index.
    public func workingStatus(in repository: Repository) async throws -> WorkingStatus {
        Self.parseStatus(try await run(["status", "--porcelain=v2", "-z"], in: repository).stdout)
    }

    /// Records end with NUL: `1 XY …8 fields… path`, `2 XY …9 fields… path` then the old path as a field of its own,
    /// `u XY …10 fields… path`, `? path` and `! path`. X is the index side, Y the worktree side, `.` for unchanged.
    static func parseStatus(_ data: Data) -> WorkingStatus {
        let fields = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        var status = WorkingStatus()
        var index = 0
        while index < fields.count {
            let field = fields[index]
            index += 1
            guard let kind = field.first else { continue }
            switch kind {
            case "1", "2":
                let parts = field.split(separator: " ", maxSplits: kind == "1" ? 8 : 9, omittingEmptySubsequences: false)
                guard parts.count == (kind == "1" ? 9 : 10), parts[1].count == 2 else { continue }
                let xy = Array(parts[1])
                let path = String(parts[parts.count - 1])
                if xy[0] != "." { status.staged += 1 }
                if xy[1] != "." {
                    status.unstaged += 1
                    status.unstagedPaths.append(path)
                }
                status.paths.insert(path)
                if kind == "2", index < fields.count {
                    status.paths.insert(fields[index])
                    index += 1
                }
            case "u":
                let parts = field.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                guard parts.count == 11 else { continue }
                status.conflicted += 1
                status.paths.insert(String(parts[10]))
                status.conflictedPaths.append(String(parts[10]))
            case "?":
                let path = String(field.dropFirst(2))
                status.untracked += 1
                status.paths.insert(path)
                status.untrackedPaths.append(path)
            default:
                continue
            }
        }
        return status
    }

    /// The unstaged diff names its files when they take at most this many bytes, well inside `ARG_MAX` (1 MiB).
    static let pathspecLimit = 256 * 1024

    /// What's staged and what isn't, read at once with porcelain `diff`. The options keep a user's diff settings, such as
    /// `diff.noprefix`, `color.diff` and `diff.submodule`, from changing what's read. A file in conflict is left out
    /// (`--diff-filter=u`): it's compared with our side instead (`--ours`), conflict markers and all.
    ///
    /// Porcelain `diff` against the worktree refreshes the index and writes it, taking `index.lock`, when it meets a
    /// file whose time changed but not its content, and `GIT_OPTIONAL_LOCKS=0` doesn't stop it (Apple Git 2.54, checked
    /// 2026-12-03). `diff.autoRefreshIndex=false` stops it, but then such a file is listed by name alone, so the diff is
    /// limited to the files `status` found changed, and any other is left out by `changes`.
    public func workingChanges(_ status: WorkingStatus, in repository: Repository, patchLimit: Int = Git.patchLimit) async throws -> WorkingChanges {
        let diff = ["diff", "--no-color", "--submodule=short", "--src-prefix=a/", "--dst-prefix=b/", "--diff-filter=u"]
        async let staged = changes(diff: diff + ["--cached"], targets: [], in: repository, patchLimit: patchLimit)
        let named = status.unstagedPaths + status.conflictedPaths
        let paths = named.reduce(0) { $0 + $1.utf8.count + 1 } <= Self.pathspecLimit ? named : []
        async let unstaged = named.isEmpty ? ([], false)
            : changes(diff: ["-c", "diff.autoRefreshIndex=false", "--literal-pathspecs"] + diff + ["--ours"], targets: [], paths: paths, in: repository, patchLimit: patchLimit)
        let untracked = Self.untrackedFiles(status.untrackedPaths, root: URL(fileURLWithPath: repository.path))
        let (stagedFiles, stagedTooLarge) = try await staged
        let (unstagedFiles, unstagedTooLarge) = try await unstaged
        return WorkingChanges(staged: stagedFiles, unstaged: Self.markingConflicts(unstagedFiles, status.conflictedPaths),
                              untracked: untracked, isPatchTooLarge: stagedTooLarge || unstagedTooLarge)
    }

    /// The files in conflict, marked so. One that's the same as our side, or that our side deleted, has no diff, so it's
    /// added without one.
    static func markingConflicts(_ files: [ChangedFile], _ conflictedPaths: [String]) -> [ChangedFile] {
        let conflicted = Set(conflictedPaths)
        var marked = files.map { file in
            var file = file
            if conflicted.contains(file.path) {
                file.status = .unmerged
            }
            return file
        }
        let listed = Set(files.map(\.path))
        marked += conflictedPaths.filter { !listed.contains($0) }.map { ChangedFile(path: $0, status: .unmerged, hunks: []) }
        return marked
    }

    /// Untracked files as added ones: a small text file with its lines. A binary file, a large one or one past the
    /// total comes without them, marked binary or not; a folder git lists whole (`dir/`), a symbolic link or anything
    /// else that isn't a file, as just its path.
    static func untrackedFiles(_ paths: [String], root: URL) -> [ChangedFile] {
        var budget = untrackedTotal
        return paths.map { path in
            let url = root.appending(path: path)
            guard !path.hasSuffix("/"),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
                  let size = values.fileSize
            else {
                return ChangedFile(path: path, status: .added, hunks: [])
            }
            guard size <= untrackedFileLimit, size <= budget, let data = try? Data(contentsOf: url) else {
                return ChangedFile(path: path, status: .added, additions: 0, deletions: 0)
            }
            guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
                return ChangedFile(path: path, status: .added, additions: 0, deletions: 0, isBinary: true)
            }
            budget -= size
            return ChangedFile(path: path, status: .added, hunks: addedHunks(text))
        }
    }

    /// A whole new file as one hunk of added lines, through the same parser as git's patches. `"\r\n"` is one
    /// Character in Swift, so it's split on explicitly.
    static func addedHunks(_ text: String) -> [DiffHunk] {
        let isLineBreak = { (character: Character) in character == "\n" || character == "\r\n" }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: isLineBreak).map(String.init)
        let endsWithLineBreak = text.last.map(isLineBreak) ?? false
        if endsWithLineBreak {
            lines.removeLast()
        }
        guard !lines.isEmpty else { return [] }
        let patch = "@@ -0,0 +1,\(lines.count) @@\n" + lines.map { "+" + $0 + "\n" }.joined() + (endsWithLineBreak ? "" : "\\ No newline at end of file\n")
        return UnifiedDiff.parse(patch)
    }
}
