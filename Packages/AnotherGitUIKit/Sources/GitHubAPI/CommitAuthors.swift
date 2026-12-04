import Foundation

/// Who GitHub says wrote a commit (CR-17).
public enum CommitAuthor: Sendable, Equatable {
    /// The GitHub user whose email the commit's author used, and their picture.
    case user(avatarURL: URL)
    /// GitHub has the commit, but no user has its author's email.
    case noUser
    /// GitHub doesn't have the commit, such as an unpushed one.
    case unknownCommit
}

extension GitHubClient {
    /// The GitHub user behind a commit's author email, by `Commit.author.user`. The ID goes in as a variable.
    public func commitAuthor(_ id: String, owner: String, name: String) async throws -> CommitAuthor {
        struct Data: Decodable {
            struct Repository: Decodable {
                struct Object: Decodable {
                    struct Author: Decodable {
                        struct User: Decodable {
                            var avatarUrl: URL
                        }

                        var user: User?
                    }

                    var author: Author?
                }

                var object: Object?
            }

            var repository: Repository?
        }
        guard Self.isObjectID(id) else {
            return .unknownCommit
        }
        let document = """
            query CommitAuthor($owner: String!, $name: String!, $oid: GitObjectID!) { repository(owner: $owner, name: $name) { \
            object(oid: $oid) { ... on Commit { author { user { avatarUrl(size: 64) } } } } } }
            """
        let response = try await graphQL(document, variables: ["owner": .string(owner), "name": .string(name), "oid": .string(id)], as: Data.self)
        guard let author = response.data.repository?.object?.author else {
            return .unknownCommit
        }
        return author.user.map { .user(avatarURL: $0.avatarUrl) } ?? .noUser
    }

    /// The same for many commits, 50 a query for one point (M8's Contributors). IDs go in as variables; one that isn't
    /// an object ID is unknown without asking.
    public func commitAuthors(_ ids: [String], owner: String, name: String) async throws -> [String: CommitAuthor] {
        var seen = Set<String>()
        let unique = ids.filter { seen.insert($0).inserted }
        var authors: [String: CommitAuthor] = [:]
        for id in unique where !Self.isObjectID(id) {
            authors[id] = .unknownCommit
        }
        let valid = unique.filter(Self.isObjectID)
        for start in stride(from: 0, to: valid.count, by: 50) {
            let batch = Array(valid[start..<min(start + 50, valid.count)])
            let parameters = batch.indices.map { ", $o\($0): GitObjectID!" }.joined()
            let fields = batch.indices.map { "c\($0): object(oid: $o\($0)) { ... on Commit { author { user { avatarUrl(size: 64) } } } }" }
                .joined(separator: " ")
            var variables: [String: GraphQLValue] = ["owner": .string(owner), "name": .string(name)]
            for (index, id) in batch.enumerated() {
                variables["o\(index)"] = .string(id)
            }
            struct Object: Decodable {
                struct Author: Decodable {
                    struct User: Decodable {
                        var avatarUrl: URL
                    }

                    var user: User?
                }

                var author: Author?
            }
            struct Data: Decodable {
                var repository: [String: Object?]?
            }
            let response = try await graphQL("query CommitAuthors($owner: String!, $name: String!\(parameters)) { repository(owner: $owner, name: $name) { \(fields) } }",
                                             variables: variables, as: Data.self)
            for (index, id) in batch.enumerated() {
                guard let author = (response.data.repository?["c\(index)"] ?? nil)?.author else {
                    authors[id] = .unknownCommit
                    continue
                }
                authors[id] = author.user.map { .user(avatarURL: $0.avatarUrl) } ?? .noUser
            }
        }
        return authors
    }

    /// 40 hex digits for SHA-1, 64 for SHA-256, lowercase as git prints them.
    static func isObjectID(_ id: String) -> Bool {
        (id.count == 40 || id.count == 64) && id.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
