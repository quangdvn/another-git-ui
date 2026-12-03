import Foundation

/// Which history the graph walks (M7): every branch, or one branch with its upstream. It stands in for GitLens's
/// foldable lanes.
public enum GraphScope: Sendable, Hashable {
    /// Branches and remote branches, and HEAD when it's detached.
    case all
    /// The checked-out branch, or a detached HEAD, with its upstream, so its unpulled commits stay in view.
    case head
    /// A branch or remote branch, with its upstream when it's a local branch that has one.
    case branch(Ref)
}

extension Git {
    /// The revisions `scope` walks, ending with `--`; nil when there's nothing to walk: an unborn branch, or a branch
    /// that's gone.
    public func walk(_ scope: GraphScope, in info: RepositoryInfo) async throws -> [String]? {
        switch scope {
        case .all:
            return Self.walk(info)
        case .head:
            switch info.head {
            case .unborn:
                return nil
            case .detached:
                return ["HEAD", "--"]
            case .branch(let name):
                let upstream = try await upstreamRef(ofBranch: name, in: info.repository)
                return ["HEAD"] + (upstream.map { [$0] } ?? []) + ["--"]
            }
        case .branch(let ref):
            guard ref.kind == .branch || ref.kind == .remoteBranch, try await verify(ref.fullName, in: info.repository) != nil else { return nil }
            let upstream = ref.kind == .branch ? try await upstreamRef(ofBranch: ref.name, in: info.repository) : nil
            return [ref.fullName] + (upstream.map { [$0] } ?? []) + ["--"]
        }
    }

    /// The full name of `branch`'s upstream, such as `refs/remotes/origin/main`; nil without one, or once it's gone.
    /// A `for-each-ref` pattern also matches the refs under it (`refs/heads/feat` matches `refs/heads/feat/x`), so the
    /// branch is picked out by its full name.
    public func upstreamRef(ofBranch branch: String, in repository: Repository) async throws -> String? {
        let full = "refs/heads/\(branch)"
        let output = try await run(["for-each-ref", "--format=%(refname)%00%(upstream)%00%(upstream:track,nobracket)", full],
                                   in: repository, environment: ["LC_ALL": "C"])
        for line in output.stdoutText.split(separator: "\n") {
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard fields.count == 3, fields[0] == full else { continue }
            return fields[1].isEmpty || fields[2] == "gone" ? nil : String(fields[1])
        }
        return nil
    }
}
