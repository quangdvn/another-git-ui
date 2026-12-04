import Diff
import Foundation

/// A commit of a pull request, and its parents: two or more for a merge (M9).
public struct PullRequestCommit: Sendable, Equatable {
    public var sha: String
    public var parents: [String]

    public init(sha: String, parents: [String]) {
        self.sha = sha
        self.parents = parents
    }

    public var parentCount: Int { parents.count }

    /// GitHub lists only a pull request's newest this many commits.
    public static let listLimit = 250
}

/// What `GET /repos/{o}/{r}/compare/{base}...{head}` says (M9).
public struct GitHubComparison: Sendable, Equatable {
    public enum Status: String, Sendable {
        /// The head only adds commits to the base.
        case ahead
        case behind
        case identical
        /// The two histories went apart, as when a branch is rewritten.
        case diverged
    }

    public var status: Status?
    public var aheadBy: Int
    /// At most `fileLimit`, with their patches.
    public var files: [PullRequestFile]

    /// GitHub lists at most this many files in a comparison.
    public static let fileLimit = 300

    public init(status: Status?, aheadBy: Int, files: [PullRequestFile]) {
        self.status = status
        self.aheadBy = aheadBy
        self.files = files
    }
}

extension GitHubClient {
    /// The pull request's newest commits, as many as GitHub lists (`PullRequestCommit.listLimit`), oldest first.
    public func pullRequestCommits(repository: String, number: Int) async throws -> [PullRequestCommit] {
        struct Entry: Decodable {
            struct Parent: Decodable { var sha: String }
            var sha: String
            var parents: [Parent]
        }
        var commits: [PullRequestCommit] = []
        for page in 1...3 {
            let response = try await get(
                "/repos/\(repository)/pulls/\(number)/commits",
                query: [URLQueryItem(name: "per_page", value: "100"), URLQueryItem(name: "page", value: "\(page)")]
            )
            let entries: [Entry]
            do {
                entries = try Self.snakeCaseDecoder.decode([Entry].self, from: response.body)
            } catch {
                throw GitHubError.decoding(String(describing: error))
            }
            commits += entries.map { PullRequestCommit(sha: $0.sha, parents: $0.parents.map(\.sha)) }
            if entries.count < 100 {
                break
            }
        }
        return commits
    }

    /// The changes from `base` to `head`. One commit is asked for, not up to 250: the files come with any page.
    public func compare(repository: String, base: String, head: String) async throws -> GitHubComparison {
        struct Body: Decodable {
            struct File: Decodable {
                var filename: String
                var previousFilename: String?
                var status: String
                var additions: Int
                var deletions: Int
                var patch: String?
            }
            var status: String?
            var aheadBy: Int?
            var files: [File]?
        }
        let response = try await get("/repos/\(repository)/compare/\(base)...\(head)", query: [URLQueryItem(name: "per_page", value: "1")])
        let body: Body
        do {
            body = try Self.snakeCaseDecoder.decode(Body.self, from: response.body)
        } catch {
            throw GitHubError.decoding(String(describing: error))
        }
        return GitHubComparison(
            status: body.status.flatMap(GitHubComparison.Status.init(rawValue:)),
            aheadBy: body.aheadBy ?? 0,
            files: (body.files ?? []).map {
                PullRequestFile(
                    path: $0.filename, previousPath: $0.previousFilename, status: $0.status,
                    additions: $0.additions, deletions: $0.deletions, hunks: $0.patch.map(UnifiedDiff.parse)
                )
            }
        )
    }

    /// The paths a commit changed, against its first parent. A commit never changes, so its ETag keeps a second read free.
    public func commitFiles(repository: String, sha: String) async throws -> [String] {
        struct Body: Decodable {
            struct File: Decodable { var filename: String }
            var files: [File]?
        }
        let response = try await get("/repos/\(repository)/commits/\(sha)", query: [])
        do {
            return try Self.snakeCaseDecoder.decode(Body.self, from: response.body).files?.map(\.filename) ?? []
        } catch {
            throw GitHubError.decoding(String(describing: error))
        }
    }
}
