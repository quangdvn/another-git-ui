import Foundation

/// A tag and the commit it names (M8).
public struct Tag: Sendable, Hashable, Identifiable {
    public var name: String
    /// The commit, through an annotated tag's own object.
    public var commit: String
    /// An annotated tag's date, else its commit's.
    public var date: Date
    /// An annotated tag's message, its first line; nil for a lightweight tag.
    public var message: String?

    public init(name: String, commit: String, date: Date, message: String? = nil) {
        self.name = name
        self.commit = commit
        self.date = date
        self.message = message
    }

    public var id: String { name }
}

extension Git {
    /// Every tag of a commit, newest first. A tag of a tree or a blob, or of another tag, is left out.
    public func tags(in repository: Repository) async throws -> [Tag] {
        let format = "%(refname:strip=2)%00%(objecttype)%00%(objectname)%00%(*objecttype)%00%(*objectname)%00%(creatordate:unix)%00%(contents:subject)"
        let output = try await run(["for-each-ref", "--sort=-creatordate", "--format=\(format)", "refs/tags"], in: repository)
        return output.stdoutText.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 7, !fields[0].isEmpty else { return nil }
            let commit = fields[1] == "commit" ? fields[2] : fields[3] == "commit" ? fields[4] : nil
            // A lightweight tag's contents are its commit's message, not a message of its own.
            let message = fields[1] == "tag" && !fields[6].isEmpty ? fields[6] : nil
            return commit.map { Tag(name: fields[0], commit: $0, date: Date(timeIntervalSince1970: TimeInterval(fields[5]) ?? 0), message: message) }
        }
    }

    /// The paths of the files in HEAD's tree (M8), from the repository's top; none on a branch with no commits yet.
    /// A bare repository has them too, which `ls-files` would refuse.
    public func trackedFiles(in repository: Repository) async throws -> [String] {
        let output = try await run(["ls-tree", "-r", "-z", "--name-only", "--full-tree", "HEAD", "--"], in: repository, allowedExits: [128])
        guard output.isSuccess else { return [] }
        return output.stdout.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    }
}
