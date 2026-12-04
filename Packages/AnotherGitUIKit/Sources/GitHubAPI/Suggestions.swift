import CryptoKit
import Foundation

extension GitHubClient {
    /// The text of each file at `commit`, by path, read in one query. A file is left out unless committing its text
    /// changes nothing else: one that is binary, cut at 512,000 bytes (`isTruncated`), missing, executable or a link
    /// (`createCommitOnBranch` writes plain files), or whose text GitHub converted from another encoding, which its blob
    /// ID then doesn't match. A fork's pull request head can be read from the base repository.
    public func fileTexts(repository: String, commit: String, paths: [String]) async throws -> [String: String] {
        struct Blob: Decodable, Sendable {
            var oid: String
            var text: String?
            var isBinary: Bool?
            var isTruncated: Bool?
        }
        struct Entry: Decodable, Sendable {
            var mode: Int
            var object: Blob?
        }
        struct Repository: Decodable, Sendable {
            var object: [String: Entry?]?
        }
        struct Data: Decodable, Sendable {
            var repository: Repository?
        }
        let parts = repository.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else {
            throw GitHubError.decoding("expected owner/name, got \(repository)")
        }
        guard !paths.isEmpty else { return [:] }
        // Paths go in variables, never into the document. A missing one comes back null beside a NOT_FOUND error.
        let declarations = paths.indices.map { ", $p\($0): String!" }.joined()
        let fields = paths.indices.map {
            "f\($0): file(path: $p\($0)) { mode object { ... on Blob { oid text isBinary isTruncated } } }"
        }.joined(separator: "\n        ")
        let document = """
        query FileTexts($owner: String!, $name: String!, $commit: String!\(declarations)) {
          repository(owner: $owner, name: $name) {
            object(expression: $commit) {
              ... on Commit {
                \(fields)
              }
            }
          }
        }
        """
        var variables: [String: GraphQLValue] = ["owner": .string(parts[0]), "name": .string(parts[1]), "commit": .string(commit)]
        for (index, path) in paths.enumerated() {
            variables["p\(index)"] = .string(path)
        }
        let response = try await graphQL(document, variables: variables, as: Data.self)
        guard let found = response.data.repository else {
            throw GitHubError.graphQL(response.errors)
        }
        var texts: [String: String] = [:]
        for (index, path) in paths.enumerated() {
            if let entry = found.object?["f\(index)"] ?? nil, entry.mode == Self.regularFileMode, let blob = entry.object,
               blob.isBinary != true, blob.isTruncated != true, let text = blob.text, Self.blobID(of: text, like: blob.oid) == blob.oid.lowercased() {
                texts[path] = text
            }
        }
        return texts
    }

    /// Git's mode for a file that is neither executable nor a link (100644).
    static let regularFileMode = 0o100644

    /// Git's ID for a blob of `text` as UTF-8, with the hash `oid` uses: SHA-1 for 40 hex digits, SHA-256 for 64.
    static func blobID(of text: String, like oid: String) -> String? {
        let bytes = Foundation.Data(text.utf8)
        var object = Foundation.Data("blob \(bytes.count)\0".utf8)
        object.append(bytes)
        let digest: [UInt8]
        switch oid.count {
        case 40: digest = Array(Insecure.SHA1.hash(data: object))
        case 64: digest = Array(SHA256.hash(data: object))
        default: return nil
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Commits `files` (path to new text) to `branch` of `repository` in one commit, and returns its ID. GitHub refuses
    /// when the branch no longer points at `expectedHeadOid`, so nothing pushed since is overwritten.
    public func createCommit(
        onBranch branch: String, repository: String, expectedHeadOid: String, headline: String, files: [String: String]
    ) async throws -> String {
        let additions: [GraphQLValue] = files.keys.sorted().map { path in
            .object(["path": .string(path), "contents": .string(Data(files[path, default: ""].utf8).base64EncodedString())])
        }
        let input: GraphQLValue = .object([
            "branch": .object(["repositoryNameWithOwner": .string(repository), "branchName": .string(branch)]),
            "message": .object(["headline": .string(headline)]),
            "fileChanges": .object(["additions": .list(additions)]),
            "expectedHeadOid": .string(expectedHeadOid),
        ])
        let response = try await mutate("""
        mutation CreateCommitOnBranch($input: CreateCommitOnBranchInput!) {
          createCommitOnBranch(input: $input) { commit { oid } }
        }
        """, variables: ["input": input])
        guard let oid = response.data["createCommitOnBranch", "commit", "oid"]?.string else {
            throw GitHubError.decoding("createCommitOnBranch returned no commit")
        }
        return oid
    }
}
