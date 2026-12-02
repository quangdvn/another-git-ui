import Foundation

/// The user a client's token belongs to.
public struct Viewer: Sendable, Equatable, Decodable {
    public var login: String
    public var avatarURL: URL?

    enum CodingKeys: String, CodingKey {
        case login
        case avatarURL = "avatar_url"
    }
}

extension GitHubClient {
    /// `GET /user`, once per account and launch, for the toolbar's avatar.
    public func viewer() async throws -> Viewer {
        try JSONDecoder().decode(Viewer.self, from: try await get("/user").body)
    }
}
