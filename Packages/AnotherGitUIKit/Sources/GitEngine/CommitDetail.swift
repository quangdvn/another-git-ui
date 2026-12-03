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
    ///
    /// The counts and the patch's sections are matched to the files by path, not by place: a type change has two
    /// sections, and a file whose time changed but not its content, which a diff that doesn't refresh the index meets,
    /// is listed by name alone. Such a file, with neither a count nor a section, isn't changed, so it's left out.
    func changes(diff: [String], targets: [String], paths: [String] = [], in repository: Repository, patchLimit: Int) async throws -> (files: [ChangedFile], isPatchTooLarge: Bool) {
        async let names = run(diff + ["-z", "--name-status", "-M"] + targets + ["--"] + paths, in: repository).stdout
        async let counts = run(diff + ["-z", "--numstat", "-M", "--no-ext-diff", "--no-textconv"] + targets + ["--"] + paths, in: repository).stdout
        async let patch = run(diff + ["-p", "-M", "--no-ext-diff", "--no-textconv"] + targets + ["--"] + paths, in: repository, outputLimit: patchLimit).stdout
        var files = Self.parseNameStatus(try await names)
        let numbers = Dictionary(Self.parseNumstat(try await counts).map { ($0.path, $0) }) { first, _ in first }
        var sections: [String: String] = [:]
        var isTooLarge = false
        do {
            sections = Self.fileSections(try await patch)
        } catch GitError.tooLarge {
            isTooLarge = true
        }
        files.removeAll { numbers[$0.path] == nil && sections[$0.path] == nil }
        for index in files.indices {
            let file = files[index]
            let isBinary = sections[file.path].map { $0.contains("\nBinary files ") || $0.contains("\nGIT binary patch") }
            let hunks = isBinary == false ? sections[file.path].map(UnifiedDiff.parse) : nil
            if let number = numbers[file.path] {
                files[index].additions = number.additions ?? 0
                files[index].deletions = number.deletions ?? 0
                files[index].isBinary = number.additions == nil
                files[index].hunks = hunks
            } else {
                // Not counted: counted from the hunks.
                files[index] = ChangedFile(path: file.path, previousPath: file.previousPath, status: file.status, hunks: hunks, isBinary: isBinary ?? false)
            }
        }
        return (files, isTooLarge)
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

    /// The patch cut into one section per file, keyed by the file's path, the new one for a rename or copy. A section
    /// starts at `diff --git`, or at `* Unmerged path` for a file in conflict. A type change, such as a file that became a
    /// symbolic link, is a deletion and a creation of one path: the creation's hunks follow the deletion's, without its
    /// header, whose `---` and `+++` lines would read as changed lines there. It's cut as bytes: in a Swift string
    /// "\r\n" is a single character, so splitting on "\n" would miss the lines of a CRLF file.
    static func fileSections(_ patch: Data) -> [String: String] {
        let starts = [Array("diff --git ".utf8), Array("* Unmerged path ".utf8)]
        let newPaths = [Array("rename to ".utf8), Array("copy to ".utf8)]
        var sections: [String: String] = [:]
        var current = Data()
        var start: Data?
        var newPath: Data?
        var isInHeader = false
        /// Where the section's first hunk starts in `current`.
        var hunksStart: Int?
        func close() {
            if let start, let path = sectionPath(start: start, newPath: newPath) {
                if let first = sections[path] {
                    sections[path] = first + (hunksStart.map { String(decoding: current[$0...], as: UTF8.self) } ?? "")
                } else {
                    sections[path] = String(decoding: current, as: UTF8.self)
                }
            }
            current.removeAll(keepingCapacity: true)
            start = nil
            newPath = nil
            hunksStart = nil
        }
        for line in patch.split(separator: 0x0A, omittingEmptySubsequences: false) {
            if starts.contains(where: { line.starts(with: $0) }) {
                close()
                start = Data(line)
                isInHeader = true
            } else if isInHeader {
                if line.starts(with: Array("@@".utf8)) {
                    isInHeader = false
                    hunksStart = current.count
                } else if let prefix = newPaths.first(where: { line.starts(with: $0) }) {
                    newPath = Data(line.dropFirst(prefix.count))
                }
            }
            current.append(contentsOf: line)
            current.append(0x0A)
        }
        close()
        return sections
    }

    /// The path of the section that starts with `start`: `newPath` from `rename to` or `copy to`, else the path after
    /// `* Unmerged path`, else the one in `diff --git a/<path> b/<path>`, whose halves are the same then.
    static func sectionPath(start: Data, newPath: Data?) -> String? {
        if let newPath {
            return unquotedPath(Array(newPath))
        }
        let unmerged = Array("* Unmerged path ".utf8)
        if start.starts(with: unmerged) {
            return String(decoding: start.dropFirst(unmerged.count), as: UTF8.self)
        }
        let rest = Array(start.dropFirst("diff --git ".utf8.count))
        if rest.first == UInt8(ascii: "\"") {
            // `"a/…" "b/…"`.
            guard let old = unquote(rest, from: 0), old.end < rest.count, rest[old.end] == UInt8(ascii: " "),
                  let new = unquote(rest, from: old.end + 1), new.bytes.count > 2 else { return nil }
            return String(decoding: new.bytes.dropFirst(2), as: UTF8.self)
        }
        guard rest.count >= 5, (rest.count - 5) % 2 == 0 else { return nil }
        let length = (rest.count - 5) / 2
        guard rest[2 + length] == UInt8(ascii: " "), rest[2..<(2 + length)].elementsEqual(rest[(5 + length)...]) else { return nil }
        return String(decoding: rest[(5 + length)...], as: UTF8.self)
    }

    /// A path as git writes it in a patch's header: as it is, or in double quotes with C escapes when it has a quote, a
    /// backslash or a control character (`core.quotepath=off` leaves other characters as they are).
    static func unquotedPath(_ bytes: [UInt8]) -> String {
        guard bytes.first == UInt8(ascii: "\""), let unquoted = unquote(bytes, from: 0) else { return String(decoding: bytes, as: UTF8.self) }
        return String(decoding: unquoted.bytes, as: UTF8.self)
    }

    /// The bytes of the quoted string at `start`, and the index past its closing quote.
    static func unquote(_ bytes: [UInt8], from start: Int) -> (bytes: [UInt8], end: Int)? {
        guard start < bytes.count, bytes[start] == UInt8(ascii: "\"") else { return nil }
        let escapes: [UInt8: UInt8] = [UInt8(ascii: "a"): 7, UInt8(ascii: "b"): 8, UInt8(ascii: "t"): 9, UInt8(ascii: "n"): 10,
                                       UInt8(ascii: "v"): 11, UInt8(ascii: "f"): 12, UInt8(ascii: "r"): 13]
        let octal = { (byte: UInt8) -> UInt8? in (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(byte) ? byte - UInt8(ascii: "0") : nil }
        var result: [UInt8] = []
        var index = start + 1
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") {
                return (result, index + 1)
            }
            guard byte == UInt8(ascii: "\\"), index + 1 < bytes.count else {
                result.append(byte)
                index += 1
                continue
            }
            let next = bytes[index + 1]
            if index + 3 < bytes.count, let high = octal(next), high <= 3, let middle = octal(bytes[index + 2]), let low = octal(bytes[index + 3]) {
                result.append(high << 6 | middle << 3 | low)
                index += 4
            } else {
                result.append(escapes[next] ?? next)
                index += 2
            }
        }
        return nil
    }
}
