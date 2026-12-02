import Foundation

/// What a token's account may do in a repository.
public enum RepositoryAccess: Sendable, Equatable {
    case none
    case read
    case push
}

extension GitHubClient {
    /// The base64 bodies of the SSH keys on the token's own account (`GET /user/keys`). An enterprise-managed
    /// account's keys are hidden from every other account, so each account reads its own.
    public func userKeys() async throws -> Set<String> {
        struct Key: Decodable { var key: String }
        let body = try await get("/user/keys", query: [URLQueryItem(name: "per_page", value: "100")]).body
        return Set(try JSONDecoder().decode([Key].self, from: body).compactMap { key in
            key.key.split(separator: " ").dropFirst().first.map(String.init)
        })
    }

    /// The token's access to `owner/name`: `.none` when GitHub hides it (404), or an org's SAML SSO blocks the token.
    public func repositoryAccess(owner: String, name: String) async throws -> RepositoryAccess {
        struct Repository: Decodable {
            struct Permissions: Decodable {
                var admin: Bool?
                var maintain: Bool?
                var push: Bool?
            }
            var permissions: Permissions?
        }
        do {
            let permissions = try JSONDecoder().decode(Repository.self, from: try await get("/repos/\(owner)/\(name)").body).permissions
            return permissions?.admin == true || permissions?.maintain == true || permissions?.push == true ? .push : .read
        } catch GitHubError.http(let status, _) where status == 404 || status == 403 {
            return .none
        } catch GitHubError.ssoRequired {
            return .none
        }
    }
}
