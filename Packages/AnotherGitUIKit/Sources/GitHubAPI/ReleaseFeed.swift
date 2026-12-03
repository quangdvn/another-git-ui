import Foundation

/// A public release of this app, as GitHub lists it.
public struct LatestRelease: Sendable, Equatable, Codable {
    /// "0.3.0", from the tag `v0.3.0`.
    public var version: String
    public var url: URL

    public init(version: String, url: URL) {
        self.version = version
        self.url = url
    }
}

/// Reads this app's newest public release from GitHub, to say when a newer one exists (M6 step 8).
/// The repository is public, so the request carries no token: only the app's name and version, as its User-Agent.
public struct ReleaseFeed: Sendable {
    public static let latestURL = URL(string: "https://api.github.com/repos/quangdvn/another-git-ui/releases/latest")!

    public enum Answer: Sendable, Equatable {
        case release(LatestRelease, etag: String?)
        /// Unchanged since the ETag sent; it doesn't count against the rate limit.
        case notModified
        /// No release has been published yet.
        case none
    }

    private let transport: any HTTPTransport
    private let userAgent: String

    public init(transport: any HTTPTransport, userAgent: String) {
        self.transport = transport
        self.userAgent = userAgent
    }

    public func latest(etag: String?) async throws -> Answer {
        var request = URLRequest(url: Self.latestURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(GitHubHost("github.com")?.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await transport.send(request)
        switch response.statusCode {
        case 304:
            return .notModified
        case 404:
            return .none
        case 200..<300:
            struct Payload: Decodable {
                var tag_name: String
                var html_url: URL
            }
            let payload: Payload
            do {
                payload = try JSONDecoder().decode(Payload.self, from: data)
            } catch {
                throw GitHubError.decoding(String(describing: error))
            }
            let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
            return .release(LatestRelease(version: version, url: payload.html_url), etag: response.value(forHTTPHeaderField: "ETag"))
        default:
            try GitHubClient.check(response, data)
            throw GitHubError.http(status: response.statusCode, message: "The latest release couldn't be read.")
        }
    }
}
