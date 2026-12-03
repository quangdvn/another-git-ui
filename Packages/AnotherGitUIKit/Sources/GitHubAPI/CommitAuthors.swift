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
        guard (id.count == 40 || id.count == 64) && id.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else {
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
}
