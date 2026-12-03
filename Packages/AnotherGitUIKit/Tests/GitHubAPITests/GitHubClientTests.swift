import Foundation
import Testing
@testable import GitHubAPI

/// Hands out `gho_TEST1`, then `gho_TEST2` after each refusal, and records the refused tokens.
actor FakeTokens {
    private(set) var rejected: [String] = []
    var refreshes: Int { rejected.count }

    func next(rejected token: String?) -> String {
        if let token {
            rejected.append(token)
        }
        return "gho_TEST\(refreshes + 1)"
    }
}

@Suite struct GitHubClientTests {
    let host = GitHubHost("github.com")!

    func client(_ transport: FakeHTTPTransport, tokens: FakeTokens = FakeTokens()) -> GitHubClient {
        GitHubClient(host: host, transport: transport) { rejected in await tokens.next(rejected: rejected) }
    }

    @Test func sendsVersionedAuthorizedRequestsAndRecordsRateLimits() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"{"login":"octo"}"#, headers: [
                "x-ratelimit-limit": "5000", "x-ratelimit-remaining": "4999", "x-ratelimit-used": "1",
                "x-ratelimit-reset": "1796100000", "x-ratelimit-resource": "core",
            ], to: request)
        }
        let github = client(transport)
        let response = try await github.get("/user")

        let request = try #require(transport.requests.first)
        #expect(request.url?.absoluteString == "https://api.github.com/user")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer gho_TEST1")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2026-03-10")
        #expect(response.status == 200)
        #expect(await github.rateLimits["core"]?.remaining == 4999)
    }

    @Test func notModifiedServesTheCachedBody() async throws {
        let transport = FakeHTTPTransport { request in
            request.value(forHTTPHeaderField: "If-None-Match") == #""v1""#
                ? HTTPURLResponse.reply(304, headers: ["ETag": #""v1""#, "X-Poll-Interval": "60"], to: request)
                : HTTPURLResponse.reply(200, "[1]", headers: ["ETag": #""v1""#, "X-Poll-Interval": "60"], to: request)
        }
        let github = client(transport)
        let first = try await github.get("/notifications")
        let second = try await github.get("/notifications")

        #expect(!first.isNotModified)
        #expect(second.isNotModified)
        #expect(second.body == Data("[1]".utf8))
        #expect(second.pollInterval == 60)
    }

    @Test func unauthorizedReadsAFreshTokenAndRetriesOnce() async throws {
        let transport = FakeHTTPTransport { request in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer gho_TEST2"
                ? HTTPURLResponse.reply(200, "{}", to: request)
                : HTTPURLResponse.reply(401, #"{"message":"Bad credentials"}"#, to: request)
        }
        let tokens = FakeTokens()
        _ = try await client(transport, tokens: tokens).get("/user")
        #expect(transport.requests.count == 2)
        #expect(await tokens.rejected == ["gho_TEST1"])
    }

    @Test func persistentUnauthorizedIsReported() async {
        let transport = FakeHTTPTransport { request in HTTPURLResponse.reply(401, #"{"message":"Bad credentials"}"#, to: request) }
        await #expect(throws: GitHubError.unauthorized) {
            try await client(transport).get("/user")
        }
        #expect(transport.requests.count == 2)
    }

    @Test(arguments: [
        (403, ["X-GitHub-SSO": "required; url=https://github.com/orgs/acme/sso?authorization_request=abc"],
         GitHubError.ssoRequired(URL(string: "https://github.com/orgs/acme/sso?authorization_request=abc")!)),
        (403, ["x-ratelimit-limit": "5000", "x-ratelimit-remaining": "0", "x-ratelimit-reset": "1796100000"],
         GitHubError.rateLimited(resetAt: Date(timeIntervalSince1970: 1796100000))),
        (500, [:], GitHubError.http(status: 500, message: "Server Error")),
    ])
    func failuresBecomeTypedErrors(status: Int, headers: [String: String], expected: GitHubError) async {
        let transport = FakeHTTPTransport { request in HTTPURLResponse.reply(status, #"{"message":"Server Error"}"#, headers: headers, to: request) }
        await #expect(throws: expected) {
            try await client(transport).get("/user")
        }
    }

    @Test func secondaryRateLimitWaitsForRetryAfter() async {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(429, #"{"message":"You have exceeded a secondary rate limit."}"#, headers: ["Retry-After": "30"], to: request)
        }
        let start = Date()
        do {
            _ = try await client(transport).get("/user")
            Issue.record("expected a rate-limit error")
        } catch let GitHubError.rateLimited(resetAt) {
            #expect((29...31).contains(resetAt.timeIntervalSince(start)))
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test func graphQLReturnsDataAlongsideErrorsAndPartialSSO() async throws {
        struct Viewer: Decodable, Sendable { var viewer: Login }
        struct Login: Decodable, Sendable { var login: String }
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"""
            {"data":{"viewer":{"login":"octo"}},"errors":[{"type":"FORBIDDEN","message":"Resource protected by organization SAML enforcement."}]}
            """#, headers: ["X-GitHub-SSO": "partial-results; organizations=111,222"], to: request)
        }
        let response = try await client(transport).graphQL("query($q: String!) { viewer { login } }", variables: ["q": "is:pr", "first": 50], as: Viewer.self)

        #expect(response.data.viewer.login == "octo")
        #expect(response.errors == [GraphQLError(message: "Resource protected by organization SAML enforcement.", type: "FORBIDDEN")])
        #expect(response.ssoPartialOrganizations == ["111", "222"])
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.github.com/graphql")
        let body = try JSONSerialization.jsonObject(with: try #require(request.httpBody)) as? [String: Any]
        #expect((body?["variables"] as? [String: Any])?["first"] as? Int == 50)
    }

    @Test func graphQLWithoutDataThrowsItsErrors() async {
        struct Anything: Decodable, Sendable {}
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"{"data":null,"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a Repository."}]}"#, to: request)
        }
        await #expect(throws: GitHubError.graphQL([GraphQLError(message: "Could not resolve to a Repository.", type: "NOT_FOUND")])) {
            try await client(transport).graphQL("{ repository(owner:\"a\", name:\"b\") { id } }", as: Anything.self)
        }
    }

    @Test(arguments: [
        ("github.com", "https://api.github.com", "https://api.github.com/graphql", "2026-03-10"),
        ("acme.ghe.com", "https://api.acme.ghe.com", "https://api.acme.ghe.com/graphql", "2026-03-10"),
        ("git.example.com", "https://git.example.com/api/v3", "https://git.example.com/api/graphql", "2022-11-28"),
    ])
    func hostEndpoints(name: String, rest: String, graphQL: String, apiVersion: String) async throws {
        let host = try #require(GitHubHost(name))
        #expect(host.restBase.absoluteString == rest)
        #expect(host.graphQLURL.absoluteString == graphQL)
        let transport = FakeHTTPTransport { HTTPURLResponse.reply(200, "{}", to: $0) }
        _ = try await GitHubClient(host: host, transport: transport) { _ in "gho_TEST" }.get("/user")
        #expect(transport.requests.first?.url?.absoluteString == rest + "/user")
        #expect(transport.requests.first?.value(forHTTPHeaderField: "X-GitHub-Api-Version") == apiVersion)
    }

    @Test func readsTheViewersLoginAndAvatar() async throws {
        let transport = FakeHTTPTransport { request in
            HTTPURLResponse.reply(200, #"{"login":"octo","id":1,"avatar_url":"https://avatars.githubusercontent.com/u/1?v=4"}"#, to: request)
        }
        let viewer = try await client(transport).viewer()
        #expect(transport.requests.first?.url?.path() == "/user")
        #expect(viewer == Viewer(login: "octo", avatarURL: URL(string: "https://avatars.githubusercontent.com/u/1?v=4")))
    }

    /// CR-03: an account's own SSH keys, and what it may do in a repository.
    @Test func readsKeyBodiesAndRepositoryAccess() async throws {
        let transport = FakeHTTPTransport { request in
            switch request.url?.path() {
            case "/user/keys": HTTPURLResponse.reply(200, #"[{"id":1,"key":"ssh-ed25519 AAAAone"},{"id":2,"key":"ssh-rsa AAAAtwo"}]"#, to: request)
            case "/repos/acme/tool": HTTPURLResponse.reply(200, #"{"name":"tool","permissions":{"admin":false,"maintain":false,"push":true,"pull":true}}"#, to: request)
            case "/repos/acme/public": HTTPURLResponse.reply(200, #"{"name":"public","permissions":{"admin":false,"push":false,"pull":true}}"#, to: request)
            default: HTTPURLResponse.reply(404, #"{"message":"Not Found"}"#, to: request)
            }
        }
        let github = client(transport)
        #expect(try await github.userKeys() == ["AAAAone", "AAAAtwo"])
        #expect(try await github.repositoryAccess(owner: "acme", name: "tool") == .push)
        #expect(try await github.repositoryAccess(owner: "acme", name: "public") == .read)
        #expect(try await github.repositoryAccess(owner: "acme", name: "secret") == RepositoryAccess.none)
    }
}
