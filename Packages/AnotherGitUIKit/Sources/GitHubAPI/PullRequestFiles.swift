import Diff
import Foundation

/// One changed file from `GET /repos/{o}/{r}/pulls/{n}/files`, with its patch parsed into hunks.
public struct PullRequestFile: Sendable, Equatable, Identifiable {
    public var path: String
    public var previousPath: String?
    /// `added`, `removed`, `modified`, `renamed`, `copied`, `changed` or `unchanged`.
    public var status: String
    public var additions: Int
    public var deletions: Int
    /// Nil for binary files and for patches too large for GitHub to include.
    public var hunks: [DiffHunk]?
    /// Whether git calls the file binary; nil when that isn't known, as in GitHub's file list.
    public var isBinary: Bool?

    public init(path: String, previousPath: String?, status: String, additions: Int, deletions: Int, hunks: [DiffHunk]?, isBinary: Bool? = nil) {
        self.path = path
        self.previousPath = previousPath
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.hunks = hunks
        self.isBinary = isBinary
    }

    public var id: String { path }
}

extension GitHubClient {
    /// Every changed file, `perPage` at a time. Unlike the single-diff endpoint (HTTP 406 above 300 files),
    /// this lists up to 3,000 files.
    public func pullRequestFiles(repository: String, number: Int, perPage: Int = 100) async throws -> [PullRequestFile] {
        struct Entry: Decodable {
            var filename: String
            var previousFilename: String?
            var status: String
            var additions: Int
            var deletions: Int
            var patch: String?
        }
        var files: [PullRequestFile] = []
        var page = 1
        while true {
            let response = try await get(
                "/repos/\(repository)/pulls/\(number)/files",
                query: [URLQueryItem(name: "per_page", value: "\(perPage)"), URLQueryItem(name: "page", value: "\(page)")]
            )
            let entries: [Entry]
            do {
                entries = try Self.snakeCaseDecoder.decode([Entry].self, from: response.body)
            } catch {
                throw GitHubError.decoding(String(describing: error))
            }
            files += entries.map {
                PullRequestFile(
                    path: $0.filename, previousPath: $0.previousFilename, status: $0.status,
                    additions: $0.additions, deletions: $0.deletions, hunks: $0.patch.map(UnifiedDiff.parse)
                )
            }
            if entries.count < perPage || files.count >= 3000 {
                return files
            }
            page += 1
        }
    }
}
