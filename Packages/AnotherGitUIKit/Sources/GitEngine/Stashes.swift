import Foundation

/// A stash (M8): its place in the list, the commit that holds it, and the message git gave it.
public struct Stash: Sendable, Equatable, Identifiable {
    /// `stash@{0}` for the newest; it shifts as stashes are pushed and dropped.
    public var name: String
    /// The commit holding the tracked files as they were in the worktree.
    public var commit: String
    /// The commit it was made on, the index as it was, then, when it holds untracked files, a root commit of them.
    public var parents: [String]
    public var date: Date
    /// "WIP on main: 1a2b3c4 subject", or "On main: <message>" when it was given one.
    public var message: String

    public init(name: String, commit: String, parents: [String], date: Date, message: String) {
        self.name = name
        self.commit = commit
        self.parents = parents
        self.date = date
        self.message = message
    }

    public var id: String { commit }

    public var hasUntrackedFiles: Bool { parents.count > 2 }
}

/// A stash's changes: its tracked files against the commit it was made on, and the untracked files it holds.
public struct StashChanges: Sendable, Equatable {
    public var files: [ChangedFile]
    public var untracked: [ChangedFile]
    /// Either patch passed the limit, so its files come without their hunks.
    public var isPatchTooLarge: Bool

    public init(files: [ChangedFile], untracked: [ChangedFile], isPatchTooLarge: Bool = false) {
        self.files = files
        self.untracked = untracked
        self.isPatchTooLarge = isPatchTooLarge
    }
}

extension Git {
    /// The repository's stashes, newest first. A bare repository has none: git can't stash without a worktree, and
    /// refuses to list there.
    public func stashes(in repository: Repository) async throws -> [Stash] {
        guard !repository.isBare else { return [] }
        let output = try await run(["stash", "list", "-z", "--format=%gd%x00%H%x00%P%x00%ct%x00%gs"], in: repository).stdout
        // Five fields a stash, the last one ended by the record's NUL.
        var fields = output.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if fields.last == "" {
            fields.removeLast()
        }
        return stride(from: 0, to: fields.count - fields.count % 5, by: 5).map { start in
            Stash(name: fields[start], commit: fields[start + 1], parents: fields[start + 2].split(separator: " ").map(String.init),
                  date: Date(timeIntervalSince1970: TimeInterval(fields[start + 3]) ?? 0), message: fields[start + 4])
        }
    }

    /// A stash's tracked files against the commit it was made on, and its untracked files as the root commit that holds
    /// them. `stash show -p --include-untracked` would give both at once, but it ignores the prefixes the diff parser
    /// relies on.
    public func changes(of stash: Stash, in repository: Repository, patchLimit: Int = Git.patchLimit) async throws -> StashChanges {
        guard let base = stash.parents.first else {
            throw GitError.failed(command: "stash", message: "\(stash.name) has no parent commit.")
        }
        async let tracked = changes([base, stash.commit], in: repository, patchLimit: patchLimit)
        let untracked: (files: [ChangedFile], isPatchTooLarge: Bool) = stash.hasUntrackedFiles
            ? try await changes(["--root", stash.parents[2]], in: repository, patchLimit: patchLimit)
            : ([], false)
        let (files, isTooLarge) = try await tracked
        return StashChanges(files: files, untracked: untracked.files, isPatchTooLarge: isTooLarge || untracked.isPatchTooLarge)
    }
}
