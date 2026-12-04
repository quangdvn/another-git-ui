import Foundation

/// A local branch's upstream, and how far apart they are (M7).
public enum BranchTracking: Sendable, Equatable {
    /// No upstream is set.
    case noUpstream
    /// The upstream is set, but its ref is gone, as after its remote branch was deleted and pruned.
    case gone(upstream: String)
    case tracking(upstream: String, ahead: Int, behind: Int)

    public var upstream: String? {
        switch self {
        case .noUpstream: nil
        case .gone(let upstream), .tracking(let upstream, _, _): upstream
        }
    }
}

/// A commit's changes against its first parent (M7): lines added and deleted, and files. Binary files count as files.
public struct ChangeSize: Sendable, Equatable {
    public var added: Int
    public var deleted: Int
    public var files: Int

    public init(added: Int, deleted: Int, files: Int) {
        self.added = added
        self.deleted = deleted
        self.files = files
    }
}

extension Git {
    /// Every local branch's upstream and ahead/behind, by short name, from one `for-each-ref`. `LC_ALL=C`, because git
    /// builds with gettext translate "ahead", "behind" and "gone" (Apple's don't).
    public func branchTracking(in repository: Repository) async throws -> [String: BranchTracking] {
        let output = try await run(["for-each-ref", "--format=%(refname)%00%(upstream:short)%00%(upstream:track,nobracket)", "refs/heads"],
                                   in: repository, environment: ["LC_ALL": "C"])
        return Self.parseTracking(output.stdoutText)
    }

    /// `refs/heads/<name> NUL <upstream> NUL <track>` lines; the track is empty when in sync, else `ahead 2`, `behind 1`,
    /// `ahead 2, behind 1` or `gone`.
    static func parseTracking(_ text: String) -> [String: BranchTracking] {
        var branches: [String: BranchTracking] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard fields.count == 3, fields[0].hasPrefix("refs/heads/") else { continue }
            let name = String(fields[0].dropFirst("refs/heads/".count))
            branches[name] = tracking(upstream: String(fields[1]), track: fields[2])
        }
        return branches
    }

    /// One branch's `%(upstream:short)` and `%(upstream:track,nobracket)`, read under `LC_ALL=C`.
    static func tracking(upstream: String, track: Substring) -> BranchTracking {
        guard !upstream.isEmpty else { return .noUpstream }
        if track == "gone" {
            return .gone(upstream: upstream)
        }
        var ahead = 0
        var behind = 0
        for part in track.split(separator: ",") {
            let words = part.split(separator: " ")
            guard words.count == 2, let count = Int(words[1]) else { continue }
            if words[0] == "ahead" {
                ahead = count
            } else if words[0] == "behind" {
                behind = count
            }
        }
        return .tracking(upstream: upstream, ahead: ahead, behind: behind)
    }

    /// HEAD's commits that its upstream doesn't have (unpushed), and the upstream's that HEAD doesn't (unpulled), at most
    /// `limit` in all; nil without an upstream, as on a detached HEAD.
    public func headDivergence(in repository: Repository, limit: Int = 10_000) async throws -> (unpushed: Set<String>, unpulled: Set<String>)? {
        // Exit 128: no upstream, or its ref is gone.
        let output = try await run(["rev-list", "--left-right", "-n", String(limit), "HEAD...@{upstream}", "--"], in: repository, allowedExits: [128])
        guard output.termination == .exited(0) else { return nil }
        var unpushed = Set<String>()
        var unpulled = Set<String>()
        for line in output.stdoutText.split(separator: "\n") {
            if line.first == "<" {
                unpushed.insert(String(line.dropFirst()))
            } else if line.first == ">" {
                unpulled.insert(String(line.dropFirst()))
            }
        }
        return (unpushed, unpulled)
    }

    /// Each commit's change size against its first parent, from one `log --numstat`: 45–52 ms for 40 commits on git/git,
    /// near the top or 30,000 deep (2026-12-03). IDs that aren't hex are left out.
    public func changeSizes(of ids: [String], in repository: Repository) async throws -> [String: ChangeSize] {
        let valid = ids.filter { !$0.isEmpty && $0.allSatisfy(\.isHexDigit) }
        guard !valid.isEmpty else { return [:] }
        let output = try await run(["log", "--no-walk=unsorted", "--numstat", "-z", "--diff-merges=first-parent", "--format=%x1e%H"] + valid + ["--"], in: repository)
        return Self.parseChangeSizes(output.stdout)
    }

    /// Per commit: `0x1E <id> NUL`, then `added TAB deleted TAB path NUL` per file, the first after a newline. A rename has
    /// an empty path followed by the old and new paths; a binary file has `-` for both counts.
    static func parseChangeSizes(_ data: Data) -> [String: ChangeSize] {
        var sizes: [String: ChangeSize] = [:]
        for record in data.split(separator: 0x1E) {
            let fields = record.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard let id = fields.first, !id.isEmpty else { continue }
            sizes[id] = changeSize(fields[1...])
        }
        return sizes
    }

    /// A commit's `--numstat -z` entries added up.
    static func changeSize(_ fields: ArraySlice<String>) -> ChangeSize {
        var size = ChangeSize(added: 0, deleted: 0, files: 0)
        var index = fields.startIndex
        while index < fields.endIndex {
            let field = fields[index].hasPrefix("\n") ? String(fields[index].dropFirst()) : fields[index]
            index += 1
            let parts = field.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            size.files += 1
            size.added += Int(parts[0]) ?? 0
            size.deleted += Int(parts[1]) ?? 0
            if parts[2].isEmpty {
                index += 2
            }
        }
        return size
    }
}
