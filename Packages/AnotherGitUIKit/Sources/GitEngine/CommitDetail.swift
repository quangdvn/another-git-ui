import Diff
import Foundation

/// A file a commit changed, compared with its first parent.
public struct ChangedFile: Sendable, Equatable, Identifiable {
    public enum Status: Sendable, Equatable {
        case added
        case deleted
        case modified
        case renamed
        case copied
        case typeChanged
        /// In conflict, from `git diff` while a merge, rebase or cherry-pick stops (M7).
        case unmerged
    }

    public var path: String
    /// The path before a rename or copy.
    public var previousPath: String?
    public var status: Status
    /// Nil for a binary file, or when the whole patch was too large to load.
    public var hunks: [DiffHunk]?
    /// Lines added and deleted, from `--numstat`, so they're known even when the patch is too large to load.
    public var additions: Int
    public var deletions: Int
    /// `--numstat` counts no lines for it.
    public var isBinary: Bool

    /// Without counts, they're counted from the hunks.
    public init(path: String, previousPath: String? = nil, status: Status, hunks: [DiffHunk]? = nil, additions: Int? = nil, deletions: Int? = nil, isBinary: Bool = false) {
        self.path = path
        self.previousPath = previousPath
        self.status = status
        self.hunks = hunks
        let lines = hunks?.flatMap(\.lines) ?? []
        self.additions = additions ?? lines.count { $0.kind == .addition }
        self.deletions = deletions ?? lines.count { $0.kind == .deletion }
        self.isBinary = isBinary
    }

    public var id: String { path }
}

/// The parts of a commit that the history list leaves out: the message body, the committer and the changes.
public struct CommitDetail: Sendable, Equatable {
    public var body: String
    public var committerName: String
    public var committerEmail: String
    public var committerDate: Date
    public var files: [ChangedFile]
    /// The patch passed the limit, so the files come without their hunks.
    public var isPatchTooLarge: Bool

    public init(body: String, committerName: String, committerEmail: String, committerDate: Date, files: [ChangedFile], isPatchTooLarge: Bool = false) {
        self.body = body
        self.committerName = committerName
        self.committerEmail = committerEmail
        self.committerDate = committerDate
        self.files = files
        self.isPatchTooLarge = isPatchTooLarge
    }
}

extension Git {
    /// Patches past this size load without their hunks, as GitHub does for huge diffs.
    public static let patchLimit = 8 * 1024 * 1024

    /// The commit's body, committer and changes against its first parent (so a merge shows what it brought in), or
    /// against nothing for a root commit. `--no-ext-diff --no-textconv` keep a repository's config from running commands.
    public func detail(of commit: Commit, in repository: Repository, patchLimit: Int = Git.patchLimit) async throws -> CommitDetail {
        // `diff-tree -m --first-parent` still prints one diff per parent; naming both trees doesn't.
        let trees = commit.parents.first.map { [$0, commit.id] } ?? ["--root", commit.id]
        async let message = run(["show", "-s", "--format=%b%x00%cn%x00%ce%x00%ct", commit.id, "--"], in: repository).stdout
        async let diff = changes(trees, in: repository, patchLimit: patchLimit)

        let fields = String(decoding: try await message, as: UTF8.self).components(separatedBy: "\0")
        guard fields.count == 4 else {
            throw GitError.failed(command: "show", message: "unexpected output")
        }
        let (files, isTooLarge) = try await diff
        return CommitDetail(
            body: fields[0].trimmingCharacters(in: .whitespacesAndNewlines),
            committerName: fields[1],
            committerEmail: fields[2],
            committerDate: Date(timeIntervalSince1970: TimeInterval(fields[3].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0),
            files: files,
            isPatchTooLarge: isTooLarge
        )
    }

    /// The files changed between two trees (or, after `--root`, in a root commit) with their counts and hunks, from
    /// `diff-tree --name-status`, `--numstat` and `-p` run at once. Past `patchLimit` the files keep their counts but
    /// come without hunks.
    func changes(_ trees: [String], in repository: Repository, patchLimit: Int) async throws -> (files: [ChangedFile], isPatchTooLarge: Bool) {
        try await changes(diff: ["diff-tree", "-r", "--no-commit-id"], targets: trees, in: repository, patchLimit: patchLimit)
    }

    /// The same for any diff command: `diff` is the command with its own flags, such as `diff --cached` for what's staged
    /// (M7), `targets` what it compares, and `paths` the files it's limited to, if any.
    func changes(diff: [String], targets: [String], paths: [String] = [], in repository: Repository, patchLimit: Int) async throws -> (files: [ChangedFile], isPatchTooLarge: Bool) {
        async let names = run(diff + ["-z", "--name-status", "-M"] + targets + ["--"] + paths, in: repository).stdout
        async let counts = run(diff + ["-z", "--numstat", "-M", "--no-ext-diff", "--no-textconv"] + targets + ["--"] + paths, in: repository).stdout
        async let patch = run(diff + ["-p", "-M", "--no-ext-diff", "--no-textconv"] + targets + ["--"] + paths, in: repository, outputLimit: patchLimit).stdout
        var files = Self.parseNameStatus(try await names)
        let numbers = Self.parseNumstat(try await counts)
        // All three commands list files in the same order; if they ever disagree, the counts come from the hunks.
        let isCounted = numbers.map(\.path) == files.map(\.path)
        if isCounted {
            for (index, number) in numbers.enumerated() {
                files[index].additions = number.additions ?? 0
                files[index].deletions = number.deletions ?? 0
                files[index].isBinary = number.additions == nil
            }
        }
        do {
            let sections = Self.fileSections(try await patch)
            // Both commands list files in the same order; if they ever disagree, show the files without diffs.
            if sections.count == files.count {
                for index in files.indices {
                    let section = sections[index]
                    files[index].hunks = section.contains("\nBinary files ") || section.contains("\nGIT binary patch") ? nil : UnifiedDiff.parse(section)
                    if !isCounted {
                        let file = files[index]
                        files[index] = ChangedFile(path: file.path, previousPath: file.previousPath, status: file.status, hunks: file.hunks)
                    }
                }
            }
            return (files, false)
        } catch GitError.tooLarge {
            return (files, true)
        }
    }

    /// `--name-status -z`: a status (`M`, `A`, `D`, `T`, `U`, or `R`/`C` with a similarity score), then one path,
    /// or two for a rename or copy.
    static func parseNameStatus(_ data: Data) -> [ChangedFile] {
        let fields = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        var files: [ChangedFile] = []
        var index = 0
        while index < fields.count {
            let status = fields[index]
            index += 1
            let isPair = status.hasPrefix("R") || status.hasPrefix("C")
            guard index + (isPair ? 1 : 0) < fields.count else { break }
            if isPair {
                files.append(ChangedFile(path: fields[index + 1], previousPath: fields[index], status: status.hasPrefix("R") ? .renamed : .copied))
                index += 2
            } else {
                let kind: ChangedFile.Status = switch status.first {
                case "A": .added
                case "D": .deleted
                case "T": .typeChanged
                case "U": .unmerged
                default: .modified
                }
                files.append(ChangedFile(path: fields[index], status: kind))
                index += 1
            }
        }
        return files
    }

    /// `--numstat -z`: lines added, lines deleted and the path, tab-separated; for a rename or copy the path is empty and
    /// the old and new paths follow as fields of their own. A binary file has `-` for both counts, so they're nil.
    static func parseNumstat(_ data: Data) -> [(path: String, additions: Int?, deletions: Int?)] {
        let fields = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        var entries: [(path: String, additions: Int?, deletions: Int?)] = []
        var index = 0
        while index < fields.count {
            let parts = fields[index].split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            index += 1
            guard parts.count == 3 else { continue }
            var path = String(parts[2])
            if path.isEmpty {
                guard index + 1 < fields.count else { break }
                path = fields[index + 1]
                index += 2
            }
            entries.append((path, Int(parts[0]), Int(parts[1])))
        }
        return entries
    }

    /// The patch cut at each `diff --git` line, one section per file. It's cut as bytes: in a Swift string "\r\n" is a
    /// single character, so splitting on "\n" would miss the lines of a CRLF file.
    static func fileSections(_ patch: Data) -> [String] {
        let marker = Array("diff --git ".utf8)
        var sections: [String] = []
        var current = Data()
        for line in patch.split(separator: 0x0A, omittingEmptySubsequences: false) {
            if line.starts(with: marker), !current.isEmpty {
                sections.append(String(decoding: current, as: UTF8.self))
                current.removeAll(keepingCapacity: true)
            }
            current.append(contentsOf: line)
            current.append(0x0A)
        }
        if current.contains(where: { $0 != 0x0A }) {
            sections.append(String(decoding: current, as: UTF8.self))
        }
        return sections
    }
}
