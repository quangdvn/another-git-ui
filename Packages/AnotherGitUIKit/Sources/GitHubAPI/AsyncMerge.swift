import Foundation

/// A merge GitHub runs in the background (`merge-async`), the merge API GitHub recommends since 2026-10-01 and the
/// only one that lands stacked pull requests.
public struct AsyncMerge: Sendable, Equatable {
    public enum Status: String, Sendable, Decodable {
        case pending, merged, enqueued, failed
    }

    public var status: Status
    /// Identifies a pending merge, to poll.
    public var id: String?
    /// GitHub's words, such as why the merge failed.
    public var message: String?
    /// The merge commit, once merged.
    public var commit: String?

    public init(status: Status, id: String? = nil, message: String? = nil, commit: String? = nil) {
        self.status = status
        self.id = id
        self.message = message
        self.commit = commit
    }
}

extension AsyncMerge: Decodable {
    private enum CodingKeys: String, CodingKey {
        case status, details
    }

    private struct Details: Decodable {
        var uuid: String?
        var message: String?
        var sha: String?
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(Status.self, forKey: .status)
        let details = try container.decodeIfPresent(Details.self, forKey: .details)
        id = details?.uuid
        message = details?.message
        commit = details?.sha
    }
}

extension GitHubClient {
    /// Asks GitHub to merge in the background: `PUT …/pulls/{n}/merge-async` with `merge_action: direct_merge`.
    /// `headOid` makes GitHub cancel the merge if someone pushed after the user looked. `bypassRules` is for an admin
    /// merging a blocked pull request.
    ///
    /// Returns nil when the server has no async merge (it answered 404); this client then stops asking, and the
    /// caller falls back to `merge(pullRequestID:method:headOid:)`. A 409 means a merge is already pending: its
    /// state comes back, to poll.
    public func requestMerge(
        repository: String,
        number: Int,
        method: PullRequestDetail.MergeMethod,
        headOid: String,
        bypassRules: Bool
    ) async throws -> AsyncMerge? {
        guard !asyncMergeMissing else { return nil }
        struct Body: Encodable {
            var sha: String
            var merge_method: String
            var merge_action = "direct_merge"
            var bypass_rules: Bool
        }
        let body = try JSONEncoder().encode(Body(sha: headOid, merge_method: method.rawValue.lowercased(), bypass_rules: bypassRules))
        let url = host.restBase.appending(path: "/repos/\(repository)/pulls/\(number)/merge-async")
        let (data, response) = try await send(label: "merge-async", accepting: [404, 409]) { token in
            var request = self.request(url, token: token)
            request.httpMethod = "PUT"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            return request
        }
        if response.statusCode == 404 {
            asyncMergeMissing = true
            return nil
        }
        do {
            return try Self.decoder.decode(AsyncMerge.self, from: data)
        } catch {
            if response.statusCode == 409 {
                // The docs say a 409 carries the pending request's UUID; read it wherever it is.
                struct Pending: Decodable { var uuid: String?; var message: String? }
                if let pending = try? Self.decoder.decode(Pending.self, from: data), let id = pending.uuid {
                    return AsyncMerge(status: .pending, id: id, message: pending.message)
                }
                try Self.check(response, data)
            }
            throw GitHubError.decoding(String(describing: error))
        }
    }

    /// A background merge's state: `GET …/merge-async/{id}`. GitHub keeps it 24 hours after its last change.
    public func asyncMerge(repository: String, number: Int, id: String) async throws -> AsyncMerge {
        guard !id.isEmpty, id.allSatisfy({ $0.isHexDigit || $0 == "-" }) else {
            throw GitHubError.decoding("The merge request's ID isn't a UUID.")
        }
        let response = try await get("/repos/\(repository)/pulls/\(number)/merge-async/\(id)")
        do {
            return try Self.decoder.decode(AsyncMerge.self, from: response.body)
        } catch {
            throw GitHubError.decoding(String(describing: error))
        }
    }
}
