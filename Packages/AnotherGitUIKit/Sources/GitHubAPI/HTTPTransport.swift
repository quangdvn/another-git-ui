import Foundation
import Synchronization

/// Sends HTTP requests. Inject `URLSessionTransport` in the app and `FakeHTTPTransport` in tests.
public protocol HTTPTransport: Sendable {
    /// With `followRedirects: false`, a 3xx comes back as the response, e.g. to read a signed `Location`.
    func send(_ request: URLRequest, followRedirects: Bool) async throws -> (Data, HTTPURLResponse)
}

extension HTTPTransport {
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await send(request, followRedirects: true)
    }
}

/// One per account. No URL cache, so every 304 reaches our own ETag store instead of being hidden.
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest, followRedirects: Bool) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request, delegate: followRedirects ? nil : NoRedirects.shared)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = NoRedirects()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

/// A scripted transport for tests: `handler` answers every request, and `requests` records what was sent.
public final class FakeHTTPTransport: HTTPTransport {
    public typealias Handler = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let handler: Handler
    private let log = Mutex<[(request: URLRequest, followRedirects: Bool)]>([])

    public init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    public var requests: [URLRequest] {
        log.withLock { $0.map(\.request) }
    }

    /// Whether each request in `requests` was allowed to follow redirects.
    public var followedRedirects: [Bool] {
        log.withLock { $0.map(\.followRedirects) }
    }

    public func send(_ request: URLRequest, followRedirects: Bool) async throws -> (Data, HTTPURLResponse) {
        log.withLock { $0.append((request, followRedirects)) }
        return try await handler(request)
    }
}

extension HTTPURLResponse {
    /// A canned response for `FakeHTTPTransport` handlers.
    public static func reply(
        _ status: Int,
        _ body: String = "",
        headers: [String: String] = [:],
        to request: URLRequest
    ) -> (Data, HTTPURLResponse) {
        let url = request.url ?? URL(filePath: "/")
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/2", headerFields: headers)!)
    }
}
