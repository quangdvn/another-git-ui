import Foundation

/// One `/notifications` thread (unread, for the token's user).
public struct NotificationThread: Sendable, Hashable, Decodable, Identifiable {
    public struct Subject: Sendable, Hashable, Decodable {
        public var title: String
        /// The API URL, e.g. `https://api.github.com/repos/o/r/pulls/1`; nil for some subject types.
        public var url: URL?
        public var type: String

        public init(title: String, url: URL?, type: String) {
            self.title = title
            self.url = url
            self.type = type
        }
    }

    public struct Repository: Sendable, Hashable, Decodable {
        public var fullName: String

        public init(fullName: String) {
            self.fullName = fullName
        }
    }

    public var id: String
    /// Why the user got it: `review_requested`, `mention`, `assign`, `author`, …
    public var reason: String
    public var unread: Bool
    public var updatedAt: Date
    public var subject: Subject
    public var repository: Repository

    public init(id: String, reason: String, unread: Bool, updatedAt: Date, subject: Subject, repository: Repository) {
        self.id = id
        self.reason = reason
        self.unread = unread
        self.updatedAt = updatedAt
        self.subject = subject
        self.repository = repository
    }

    /// The pull request's number, from a subject URL such as `…/repos/o/r/pulls/12`.
    public var pullRequestNumber: Int? {
        guard let parts = subject.url?.pathComponents, parts.count >= 2, parts[parts.count - 2] == "pulls" else { return nil }
        return Int(parts[parts.count - 1])
    }

    /// The pull request it's about, if it's about one.
    public var pullRequest: PullRequestReference? {
        pullRequestNumber.map { PullRequestReference(repository: repository.fullName, number: $0) }
    }

    /// The page to open in a browser: `/repos/o/r/pulls/1` (github.com or `/api/v3` on GHES) becomes `/o/r/pull/1`.
    public var webURL: URL? {
        guard let url = subject.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let range = components.path.range(of: "/repos/") else {
            return nil
        }
        var path = String(components.path[range.upperBound...])
        path = path.replacingOccurrences(of: "/pulls/", with: "/pull/")
        components.path = "/" + path
        if components.host == "api.github.com" {
            components.host = "github.com"
        } else if let host = components.host, host.hasPrefix("api."), host.hasSuffix(".ghe.com") {
            components.host = String(host.dropFirst(4))
        }
        return components.url
    }
}

public struct NotificationsPage: Sendable {
    public var threads: [NotificationThread]
    /// `X-Poll-Interval`: GitHub asks clients not to poll faster than this.
    public var pollInterval: Duration
    /// True for a 304: nothing changed, and the poll didn't use rate limit.
    public var isNotModified: Bool

    public init(threads: [NotificationThread], pollInterval: Duration, isNotModified: Bool) {
        self.threads = threads
        self.pollInterval = pollInterval
        self.isNotModified = isNotModified
    }
}

extension GitHubClient {
    /// Unread notifications. Sends the cached ETag, so an unchanged inbox costs no rate limit.
    public func notifications() async throws -> NotificationsPage {
        let response = try await get("/notifications", query: [URLQueryItem(name: "per_page", value: "50")])
        let threads: [NotificationThread]
        do {
            threads = try Self.snakeCaseDecoder.decode([NotificationThread].self, from: response.body)
        } catch {
            throw GitHubError.decoding(String(describing: error))
        }
        return NotificationsPage(
            threads: threads,
            pollInterval: .seconds(response.pollInterval ?? 60),
            isNotModified: response.isNotModified
        )
    }

    static let snakeCaseDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
