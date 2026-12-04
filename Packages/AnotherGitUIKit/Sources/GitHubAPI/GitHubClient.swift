import Foundation
import os

private let log = Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "GitHubAPI")

private struct GraphQLBody: Encodable {
    var query: String
    var variables: [String: GraphQLValue]
}

private struct GraphQLEnvelope<Value: Decodable>: Decodable {
    var data: Value?
    var errors: [GraphQLError]?
}

public struct RESTResponse: Sendable {
    public var status: Int
    public var body: Data
    /// True when GitHub answered 304 and `body` is the cached copy (free: it doesn't use rate limit).
    public var isNotModified: Bool
    /// `X-Poll-Interval` in seconds, sent by endpoints such as `/notifications`.
    public var pollInterval: Int?
    /// Orgs left out of the results because the token isn't authorized for their SAML SSO.
    public var ssoPartialOrganizations: [String]
}

public struct GraphQLResponse<Value: Sendable>: Sendable {
    public var data: Value
    /// GraphQL can return data and errors together (e.g. one SSO-protected org in a search).
    public var errors: [GraphQLError]
    public var ssoPartialOrganizations: [String]
}

public enum GraphQLValue: Sendable, Encodable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral {
    case string(String)
    case int(Int)
    case bool(Bool)
    case null
    /// For an input object such as `createCommitOnBranch`'s, whose values stay out of the document like any other.
    case list([GraphQLValue])
    case object([String: GraphQLValue])

    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        case .list(let values): try container.encode(values)
        case .object(let fields): try container.encode(fields)
        }
    }
}

/// GitHub REST and GraphQL for one account. Reads its token through `token`, never stores it,
/// keeps its own ETag store, and records the rate limits from every response.
public actor GitHubClient {
    /// Returns the account's token. `rejected` is the token that just got a 401, so return a fresh one; nil otherwise.
    public typealias TokenSource = @Sendable (_ rejected: String?) async throws -> String

    public static let apiVersion = "2026-03-10"

    public nonisolated let host: GitHubHost
    let transport: any HTTPTransport
    private let token: TokenSource
    private let userAgent: String
    private var etags: [URL: (etag: String, body: Data)] = [:]
    public private(set) var rateLimits: [String: RateLimit] = [:]
    private var hostFeaturesTask: Task<HostFeatures, any Error>?
    /// Whether the server has Copilot's marks on review comments, asked once a launch (M9).
    private var copilotReviewFieldsTask: Task<Bool, Never>?
    /// Set when the server answered `merge-async` with 404, so later merges go straight to GraphQL.
    var asyncMergeMissing = false

    public init(host: GitHubHost, transport: any HTTPTransport, userAgent: String = "AnotherGitUI", token: @escaping TokenSource) {
        self.host = host
        self.transport = transport
        self.userAgent = userAgent
        self.token = token
    }

    /// The server's features, read once per client (so once per launch) and shared by concurrent callers.
    /// A failed read isn't kept, so the next call tries again.
    public func hostFeatures() async throws -> HostFeatures {
        if let task = hostFeaturesTask {
            return try await task.value
        }
        let task = Task { try await self.readHostFeatures() }
        hostFeaturesTask = task
        do {
            return try await task.value
        } catch {
            if hostFeaturesTask == task {
                hostFeaturesTask = nil
            }
            throw error
        }
    }

    /// Whether review comments have Copilot's marks (`isCopilotCodeReview`, `copilotCodeReviewSeverity`) on this server, so
    /// the pull request query may ask for them: a query with a field the server lacks fails whole. github.com has them;
    /// another server is asked for the one type, once a launch, and a failed answer counts as no, so a pull request's
    /// reloads after each action don't ask again.
    public func hasCopilotReviewFields() async -> Bool {
        guard !host.isGitHubCom else { return true }
        if let task = copilotReviewFieldsTask {
            return await task.value
        }
        let task = Task { await self.readCopilotReviewFields() }
        copilotReviewFieldsTask = task
        return await task.value
    }

    private func readCopilotReviewFields() async -> Bool {
        struct Named: Decodable { var name: String }
        struct Types: Decodable { var copilotReview: Named? }
        do {
            let types = try await graphQL(
                #"query CopilotReviewFields { copilotReview: __type(name: "CopilotCodeReviewSeverity") { name } }"#, as: Types.self
            ).data
            log.notice("copilot-review-fields: \(types.copilotReview != nil, privacy: .public)")
            return types.copilotReview != nil
        } catch {
            log.error("copilot-review-fields: lookup failed, so none: \(String(describing: error), privacy: .private)")
            return false
        }
    }

    /// `GET` a REST path such as `/notifications`, sending `If-None-Match` when an ETag is cached.
    public func get(_ path: String, query: [URLQueryItem] = []) async throws -> RESTResponse {
        var url = host.restBase.appending(path: path)
        if !query.isEmpty {
            url.append(queryItems: query)
        }
        let cached = etags[url]
        let (data, response) = try await send(label: path) { token in
            var request = self.request(url, token: token)
            if let cached {
                request.setValue(cached.etag, forHTTPHeaderField: "If-None-Match")
            }
            return request
        }
        let notModified = response.statusCode == 304 && cached != nil
        if !notModified, let etag = response.value(forHTTPHeaderField: "ETag") {
            etags[url] = (etag, data)
        }
        return RESTResponse(
            status: response.statusCode,
            body: notModified ? cached!.body : data,
            isNotModified: notModified,
            pollInterval: response.value(forHTTPHeaderField: "X-Poll-Interval").flatMap(Int.init),
            ssoPartialOrganizations: Self.ssoPartialOrganizations(response)
        )
    }

    public func graphQL<Value: Decodable & Sendable>(
        _ document: String,
        variables: [String: GraphQLValue] = [:],
        as type: Value.Type = Value.self
    ) async throws -> GraphQLResponse<Value> {
        let body = try JSONEncoder().encode(GraphQLBody(query: document, variables: variables))
        let (data, response) = try await send(label: "graphql") { token in
            var request = self.request(self.host.graphQLURL, token: token)
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            return request
        }
        let envelope: GraphQLEnvelope<Value>
        do {
            envelope = try Self.decoder.decode(GraphQLEnvelope<Value>.self, from: data)
        } catch {
            throw GitHubError.decoding(String(describing: error))
        }
        guard let value = envelope.data else {
            throw GitHubError.graphQL(envelope.errors ?? [])
        }
        return GraphQLResponse(data: value, errors: envelope.errors ?? [], ssoPartialOrganizations: Self.ssoPartialOrganizations(response))
    }

    /// Runs a mutation. Unlike queries, a failed mutation returns `{"field": null}` plus errors, so any error throws.
    @discardableResult
    public func mutate(_ document: String, variables: [String: GraphQLValue]) async throws -> GraphQLResponse<JSONValue> {
        let response = try await graphQL(document, variables: variables, as: JSONValue.self)
        guard response.errors.isEmpty else {
            throw GitHubError.graphQL(response.errors)
        }
        return response
    }

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    nonisolated func request(_ url: URL, token: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue(host.apiVersion, forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Sends with the cached token; on 401, reads a fresh token once and retries. A status in `accepting` comes back
    /// as the response instead of throwing.
    func send(
        label: String,
        followRedirects: Bool = true,
        accepting: Set<Int> = [],
        _ makeRequest: (String) -> URLRequest
    ) async throws -> (Data, HTTPURLResponse) {
        let started = ContinuousClock.now
        let first = try await token(nil)
        var (data, response) = try await transport.send(makeRequest(first), followRedirects: followRedirects)
        if response.statusCode == 401 {
            (data, response) = try await transport.send(makeRequest(try await token(first)), followRedirects: followRedirects)
        }
        let limit = RateLimit(response)
        if let limit {
            rateLimits[limit.resource] = limit
        }
        let milliseconds = Int((ContinuousClock.now - started) / .milliseconds(1))
        log.debug("\(label, privacy: .private) → \(response.statusCode, privacy: .public) remaining=\(limit?.remaining ?? -1, privacy: .public) \(milliseconds, privacy: .public) ms")
        if !accepting.contains(response.statusCode), followRedirects || !(300..<400).contains(response.statusCode) {
            try Self.check(response, data)
        }
        return (data, response)
    }

    static func check(_ response: HTTPURLResponse, _ data: Data) throws {
        let status = response.statusCode
        if (200..<300).contains(status) || status == 304 {
            return
        }
        if status == 401 {
            throw GitHubError.unauthorized
        }
        if status == 403, let header = response.value(forHTTPHeaderField: "X-GitHub-SSO"), header.hasPrefix("required"),
           let range = header.range(of: "url="), let url = URL(string: String(header[range.upperBound...])) {
            throw GitHubError.ssoRequired(url)
        }
        if status == 403 || status == 429 {
            if let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) {
                throw GitHubError.rateLimited(resetAt: Date().addingTimeInterval(seconds))
            }
            if response.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0",
               let reset = response.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(TimeInterval.init) {
                throw GitHubError.rateLimited(resetAt: Date(timeIntervalSince1970: reset))
            }
        }
        struct Message: Decodable { var message: String }
        let message = (try? JSONDecoder().decode(Message.self, from: data))?.message
            ?? String(decoding: data.prefix(200), as: UTF8.self)
        throw GitHubError.http(status: status, message: message)
    }

    /// Parses `X-GitHub-SSO: partial-results; organizations=21955855,20582480`.
    static func ssoPartialOrganizations(_ response: HTTPURLResponse) -> [String] {
        guard let header = response.value(forHTTPHeaderField: "X-GitHub-SSO"), header.hasPrefix("partial-results"),
              let range = header.range(of: "organizations=") else {
            return []
        }
        return header[range.upperBound...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
