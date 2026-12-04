import Foundation

/// A tag's release on GitHub (M8).
public struct ReleaseSummary: Sendable, Equatable {
    public var name: String?
    public var url: URL
    public var isDraft: Bool
    public var isPrerelease: Bool
    /// The repository's latest release.
    public var isLatest: Bool

    public init(name: String?, url: URL, isDraft: Bool = false, isPrerelease: Bool = false, isLatest: Bool = false) {
        self.name = name
        self.url = url
        self.isDraft = isDraft
        self.isPrerelease = isPrerelease
        self.isLatest = isLatest
    }
}

extension GitHubClient {
    /// Each tag's release, 50 tags a query for one point; a tag without one is left out. Tag names travel as variables,
    /// never in the document.
    public func releases(forTags tags: [String], owner: String, name: String) async throws -> [String: ReleaseSummary] {
        var seen = Set<String>()
        let unique = tags.filter { !$0.isEmpty && seen.insert($0).inserted }
        var releases: [String: ReleaseSummary] = [:]
        for start in stride(from: 0, to: unique.count, by: 50) {
            let batch = Array(unique[start..<min(start + 50, unique.count)])
            let parameters = batch.indices.map { ", $t\($0): String!" }.joined()
            let fields = batch.indices.map { "r\($0): release(tagName: $t\($0)) { name url isDraft isPrerelease isLatest }" }.joined(separator: " ")
            var variables: [String: GraphQLValue] = ["owner": .string(owner), "name": .string(name)]
            for (index, tag) in batch.enumerated() {
                variables["t\(index)"] = .string(tag)
            }
            struct Release: Decodable {
                var name: String?
                var url: URL
                var isDraft: Bool
                var isPrerelease: Bool
                var isLatest: Bool
            }
            struct Data: Decodable {
                var repository: [String: Release?]?
            }
            let response = try await graphQL("query Releases($owner: String!, $name: String!\(parameters)) { repository(owner: $owner, name: $name) { \(fields) } }",
                                             variables: variables, as: Data.self)
            for (index, tag) in batch.enumerated() {
                if let release = response.data.repository?["r\(index)"] ?? nil {
                    releases[tag] = ReleaseSummary(name: release.name, url: release.url, isDraft: release.isDraft, isPrerelease: release.isPrerelease,
                                                   isLatest: release.isLatest)
                }
            }
        }
        return releases
    }
}
