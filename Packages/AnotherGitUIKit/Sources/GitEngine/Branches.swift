import Foundation

/// The branches the repository header offers to switch to (CR-09).
public struct BranchList: Sendable, Equatable {
    /// Local branches, most recently committed first; the checked-out one is marked.
    public var local: [Ref]
    /// Remote branches that no local branch tracks or is named after, most recently committed first.
    public var remote: [Ref]
    /// Each local branch's upstream, as a full ref name (`refs/remotes/origin/main`), for those that have one.
    public var upstreams: [String: String]

    public init(local: [Ref] = [], remote: [Ref] = [], upstreams: [String: String] = [:]) {
        self.local = local
        self.remote = remote
        self.upstreams = upstreams
    }
}

extension Git {
    /// Local and remote branches, most recently committed first (CR-09).
    public func branches(in repository: Repository) async throws -> BranchList {
        let output = try await run(["for-each-ref", "--sort=-committerdate", "--format=%(refname)%00%(HEAD)%00%(upstream)", "refs/heads", "refs/remotes"], in: repository)
        var list = BranchList()
        for line in output.stdoutText.split(separator: "\n") {
            let parts = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard parts.count == 3, let ref = Ref.parse(parts[1] == "*" ? "HEAD -> \(parts[0])" : String(parts[0])).first else { continue }
            if ref.kind == .branch {
                list.local.append(ref)
                if !parts[2].isEmpty {
                    list.upstreams[ref.name] = String(parts[2])
                }
            } else if ref.kind == .remoteBranch {
                list.remote.append(ref)
            }
        }
        let names = Set(list.local.map(\.name))
        let upstreams = Set(list.upstreams.values)
        list.remote.removeAll { upstreams.contains($0.fullName) || names.contains(Self.localName(of: $0)) }
        return list
    }

    /// Whether tracked files differ from HEAD, staged or not. Untracked files don't count.
    public func hasTrackedChanges(in repository: Repository) async throws -> Bool {
        try await !run(["status", "--porcelain=v2", "-z", "--untracked-files=no"], in: repository).stdout.isEmpty
    }

    /// Checks a branch out with `git switch`, which refuses rather than throw changes away. A remote branch gets a local
    /// branch that tracks it, named after it; a local branch is never made up by guessing from a remote one.
    public func switchBranch(to ref: Ref, in repository: Repository) async throws {
        let arguments: [String]
        switch ref.kind {
        case .branch:
            arguments = ["switch", "--quiet", "--no-guess", ref.name]
        case .remoteBranch:
            arguments = ["switch", "--quiet", "--track", ref.fullName]
        case .tag, .head:
            throw GitError.failed(command: "switch", message: "\(ref.name) isn't a branch.")
        }
        // Checking out a large tree can take a while.
        _ = try await run(arguments, in: repository, timeout: .seconds(300))
    }

    /// `feature` for `origin/feature`: the name `git switch --track` gives the local branch.
    static func localName(of remoteBranch: Ref) -> String {
        guard let slash = remoteBranch.name.firstIndex(of: "/") else { return remoteBranch.name }
        return String(remoteBranch.name[remoteBranch.name.index(after: slash)...])
    }
}
