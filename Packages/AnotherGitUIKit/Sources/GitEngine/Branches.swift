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

/// A branch as the repository's Branches tab shows it (M8).
public struct BranchInfo: Sendable, Equatable, Identifiable {
    /// A local branch, with the checked-out one marked, or a remote branch.
    public var ref: Ref
    /// A local branch's upstream and how far apart they are; nil for a remote branch.
    public var tracking: BranchTracking?
    /// The worktree it's checked out in, if any.
    public var worktree: String?
    public var commit: String
    /// When its last commit was made.
    public var date: Date
    public var author: String
    public var subject: String

    public init(ref: Ref, tracking: BranchTracking? = nil, worktree: String? = nil, commit: String, date: Date, author: String, subject: String) {
        self.ref = ref
        self.tracking = tracking
        self.worktree = worktree
        self.commit = commit
        self.date = date
        self.author = author
        self.subject = subject
    }

    public var id: String { ref.fullName }
}

extension Git {
    /// Every local and remote branch, most recently committed first, from one `for-each-ref` (56 ms on git/git): its
    /// upstream and ahead/behind (`LC_ALL=C`, as git builds with gettext translate them), the worktree it's checked out
    /// in, and its last commit. A remote's `HEAD` is left out.
    public func branchInfos(in repository: Repository) async throws -> [BranchInfo] {
        let format = ["%(refname)", "%(HEAD)", "%(upstream:short)", "%(upstream:track,nobracket)", "%(worktreepath)", "%(objectname)",
                      "%(committerdate:unix)", "%(authorname)", "%(subject)"].joined(separator: "%00")
        let output = try await run(["for-each-ref", "--sort=-committerdate", "--format=\(format)", "refs/heads", "refs/remotes"], in: repository,
                                   environment: ["LC_ALL": "C"])
        return output.stdoutText.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false)
            guard fields.count == 9, let ref = Ref.parse(fields[1] == "*" ? "HEAD -> \(fields[0])" : String(fields[0])).first,
                  ref.kind == .branch || ref.kind == .remoteBranch
            else {
                return nil
            }
            return BranchInfo(ref: ref, tracking: ref.kind == .branch ? Self.tracking(upstream: String(fields[2]), track: fields[3]) : nil,
                              worktree: fields[4].isEmpty ? nil : String(fields[4]), commit: String(fields[5]),
                              date: Date(timeIntervalSince1970: TimeInterval(fields[6]) ?? 0), author: String(fields[7]), subject: String(fields[8]))
        }
    }
}

/// Removing branches whose pull requests are done (M8). Deleting runs only after the user confirms the command.
extension Git {
    /// Whether `commit` is `descendant` or one of its ancestors; nil when `descendant` isn't in the repository, such as
    /// a pull request's last commit that was never fetched.
    public func isAncestor(_ commit: String, of descendant: String, in repository: Repository) async throws -> Bool? {
        guard [commit, descendant].allSatisfy(Self.isObjectID), try await verify("\(descendant)^{commit}", in: repository) != nil else { return nil }
        let output = try await run(["merge-base", "--is-ancestor", commit, descendant], in: repository, allowedExits: [1])
        guard case .exited(let code) = output.termination else { return nil }
        return code == 0
    }

    /// `git branch -D`: `-d` would refuse a branch squash-merged into another, since its commits aren't there.
    public static func deleteBranchesArguments(_ names: [String]) -> [String] {
        ["branch", "-D"] + endOfOptions(names) + names
    }

    /// Makes a deleted branch again, at the commit it had.
    public static func restoreBranchArguments(_ name: String, at commit: String) -> [String] {
        ["branch"] + endOfOptions([name]) + [name, commit]
    }

    /// Deletes local branches and their settings, such as their upstream.
    public func deleteBranches(_ names: [String], in repository: Repository) async throws {
        guard !names.isEmpty else { return }
        _ = try await run(Self.deleteBranchesArguments(names), in: repository)
    }

    /// A branch git didn't make can start with `-`, which would read as an option; the command shows the marker only then.
    static func endOfOptions(_ names: [String]) -> [String] {
        names.contains { $0.hasPrefix("-") } ? ["--end-of-options"] : []
    }

    static func isObjectID(_ text: String) -> Bool {
        (text.count == 40 || text.count == 64) && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}
