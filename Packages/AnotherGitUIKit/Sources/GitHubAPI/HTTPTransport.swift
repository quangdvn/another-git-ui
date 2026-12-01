import Foundation
import Synchronization

/// Sends HTTP requests. Inject `URLSessionTransport` in the app and `FakeHTTPTransport` in tests.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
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

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}

/// A scripted transport for tests: `handler` answers every request, and `requests` records what was sent.
public final class FakeHTTPTransport: HTTPTransport {
    public typealias Handler = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let handler: Handler
    private let log = Mutex<[URLRequest]>([])

    public init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    public var requests: [URLRequest] {
        log.withLock { $0 }
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        log.withLock { $0.append(request) }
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
