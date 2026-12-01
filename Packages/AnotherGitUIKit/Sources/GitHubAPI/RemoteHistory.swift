import Foundation

/// A commit as GitHub reports it in a file's history or blame.
public struct RemoteCommit: Sendable, Equatable, Identifiable {
    public var id: String
    public var headline: String
    public var authorName: String
    public var authoredDate: Date
    public var url: URL
    public var pullRequest: CommitPullRequest?

    public init(id: String, headline: String, authorName: String, authoredDate: Date, url: URL, pullRequest: CommitPullRequest? = nil) {
        self.id = id
        self.headline = headline
        self.authorName = authorName
        self.authoredDate = authoredDate
        self.url = url
        self.pullRequest = pullRequest
    }
}

/// A file's blame as GitHub computes it, with GitHub's own 1–10 ages, and the file's text.
public struct RemoteBlame: Sendable, Equatable {
    public struct Range: Sendable, Equatable {
        public var lines: ClosedRange<Int>
        public var age: Int
        public var commit: RemoteCommit

        public init(lines: ClosedRange<Int>, age: Int, commit: RemoteCommit) {
            self.lines = lines
            self.age = age
            self.commit = commit
        }
    }

    /// Nil for a binary file, or one too large for GitHub to return.
    public var text: String?
    public var ranges: [Range]

    public init(text: String?, ranges: [Range]) {
        self.text = text
        self.ranges = ranges
    }
}

private struct CommitNode: Decodable {
    struct Author: Decodable {
        var name: String?
    }

    struct Connection: Decodable {
        var nodes: [CommitPullRequest]
    }

    var oid: String
    var messageHeadline: String
    var authoredDate: Date
    var url: URL
    var author: Author?
    var associatedPullRequests: Connection?

    var commit: RemoteCommit {
        RemoteCommit(id: oid, headline: messageHeadline, authorName: author?.name ?? "", authoredDate: authoredDate, url: url, pullRequest: associatedPullRequests?.nodes.first)
    }

    static let fields = "oid messageHeadline authoredDate url author { name } associatedPullRequests(first: 1) { nodes { number title url state } }"
}

extension GitHubClient {
    /// The commits that changed `path`, newest first, from `revision` (a commit ID) back, by `Commit.history(path:)`.
    /// For a pull request without a local clone; one query costs a point.
    public func fileHistory(owner: String, name: String, revision: String, path: String, first: Int = 100) async throws -> [RemoteCommit] {
        struct Data: Decodable {
            struct Repository: Decodable {
                struct Object: Decodable {
                    struct History: Decodable {
                        var nodes: [CommitNode]
                    }

                    var history: History?
                }

                var object: Object?
            }

            var repository: Repository?
        }
        let document = """
        query FileHistory($owner: String!, $name: String!, $revision: String!, $path: String!, $first: Int!) {
          repository(owner: $owner, name: $name) {
            object(expression: $revision) { ... on Commit { history(path: $path, first: $first) { nodes { \(CommitNode.fields) } } } }
          }
        }
        """
        let variables: [String: GraphQLValue] = ["owner": .string(owner), "name": .string(name), "revision": .string(revision), "path": .string(path), "first": .int(first)]
        let response = try await graphQL(document, variables: variables, as: Data.self)
        return response.data.repository?.object?.history?.nodes.map(\.commit) ?? []
    }

    /// The file's blame at `revision` (`Commit.blame(path:)`) and its text (the `<revision>:<path>` blob), in one query
    /// that costs a point even for a hundred ranges with their pull requests.
    public func blame(owner: String, name: String, revision: String, path: String) async throws -> RemoteBlame {
        struct Data: Decodable {
            struct Repository: Decodable {
                struct Object: Decodable {
                    struct Blame: Decodable {
                        struct Range: Decodable {
                            var startingLine: Int
                            var endingLine: Int
                            var age: Int
                            var commit: CommitNode
                        }

                        var ranges: [Range]
                    }

                    var blame: Blame?
                }

                struct File: Decodable {
                    var text: String?
                    var isBinary: Bool?
                    var isTruncated: Bool?
                }

                var object: Object?
                var file: File?
            }

            var repository: Repository?
        }
        let document = """
        query Blame($owner: String!, $name: String!, $revision: String!, $path: String!, $file: String!) {
          repository(owner: $owner, name: $name) {
            object(expression: $revision) { ... on Commit { blame(path: $path) { ranges { startingLine endingLine age commit { \(CommitNode.fields) } } } } }
            file: object(expression: $file) { ... on Blob { text isBinary isTruncated } }
          }
        }
        """
        let variables: [String: GraphQLValue] = ["owner": .string(owner), "name": .string(name), "revision": .string(revision), "path": .string(path), "file": .string("\(revision):\(path)")]
        let response = try await graphQL(document, variables: variables, as: Data.self)
        let file = response.data.repository?.file
        let text = file?.isBinary == true || file?.isTruncated == true ? nil : file?.text
        let ranges = (response.data.repository?.object?.blame?.ranges ?? []).compactMap { range -> RemoteBlame.Range? in
            guard range.startingLine <= range.endingLine else { return nil }
            return RemoteBlame.Range(lines: range.startingLine...range.endingLine, age: range.age, commit: range.commit.commit)
        }
        return RemoteBlame(text: text, ranges: ranges)
    }
}
