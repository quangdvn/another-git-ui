import Foundation

extension GitHubClient {
    /// An Actions job's log. GitHub answers 302 with a short-lived signed URL; that second request
    /// must not carry our `Authorization` header, so redirects aren't followed automatically.
    public func jobLog(repository: String, jobID: Int) async throws -> String {
        let url = host.restBase.appending(path: "/repos/\(repository)/actions/jobs/\(jobID)/logs")
        let (data, response) = try await send(label: "job-log", followRedirects: false) { token in
            request(url, token: token)
        }
        guard (300..<400).contains(response.statusCode) else {
            return String(decoding: data, as: UTF8.self)
        }
        guard let location = response.value(forHTTPHeaderField: "Location"), let signed = URL(string: location) else {
            throw GitHubError.http(status: response.statusCode, message: "The log redirect had no location.")
        }
        let (log, logResponse) = try await transport.send(URLRequest(url: signed))
        guard (200..<300).contains(logResponse.statusCode) else {
            throw GitHubError.http(status: logResponse.statusCode, message: "The log couldn't be downloaded.")
        }
        return String(decoding: log, as: UTF8.self)
    }

    /// Merges now. `headOid` makes GitHub refuse if someone pushed after the user looked.
    public func merge(pullRequestID: String, method: PullRequestDetail.MergeMethod, headOid: String) async throws {
        try await mutate("""
        mutation($pullRequest: ID!, $method: PullRequestMergeMethod!, $head: GitObjectID!) {
          mergePullRequest(input: {pullRequestId: $pullRequest, mergeMethod: $method, expectedHeadOid: $head}) { pullRequest { id state } }
        }
        """, variables: ["pullRequest": .string(pullRequestID), "method": .string(method.rawValue), "head": .string(headOid)])
    }

    /// Merges once required reviews and checks pass.
    public func setAutoMerge(pullRequestID: String, enabled: Bool, method: PullRequestDetail.MergeMethod) async throws {
        if enabled {
            try await mutate("""
            mutation($pullRequest: ID!, $method: PullRequestMergeMethod!) {
              enablePullRequestAutoMerge(input: {pullRequestId: $pullRequest, mergeMethod: $method}) { pullRequest { id } }
            }
            """, variables: ["pullRequest": .string(pullRequestID), "method": .string(method.rawValue)])
        } else {
            try await mutate("""
            mutation($pullRequest: ID!) { disablePullRequestAutoMerge(input: {pullRequestId: $pullRequest}) { pullRequest { id } } }
            """, variables: ["pullRequest": .string(pullRequestID)])
        }
    }
}
