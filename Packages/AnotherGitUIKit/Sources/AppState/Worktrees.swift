import Foundation
import GitEngine
import GitHubAPI

/// What checking out a pull request will run, shown to the user before anything changes.
public struct CheckOutPlan: Sendable, Equatable, Identifiable {
    public var repository: Repository
    public var remote: String
    public var number: Int
    public var directory: URL

    public init(repository: Repository, remote: String, number: Int, directory: URL) {
        self.repository = repository
        self.remote = remote
        self.number = number
        self.directory = directory
    }

    public var id: String { directory.path }

    /// The commands, as the confirmation names them, ready to paste into a shell.
    public var commands: [String] {
        let location = repository.isBare ? ["--git-dir=\(repository.path)"] : ["-C", repository.path]
        return [
            Git.commandLine(location + ["fetch", "--no-tags", remote, "pull/\(number)/head"]),
            Git.commandLine(location + ["worktree", "add", "--detach", directory.path, "FETCH_HEAD"]),
        ]
    }
}

public enum WorktreeError: Error, Equatable, LocalizedError {
    case noLocalClone(repository: String)

    public var errorDescription: String? {
        switch self {
        case .noLocalClone(let repository):
            "There's no local clone of \(repository) linked. Add one under Repositories (Add Repository…, ⌘O), then check out again."
        }
    }
}

extension AppModel {
    /// Finds a linked clone of the pull request's repository, and the remote that points at it on the pull request's host.
    public func checkOutPlan(for pullRequest: PullRequestSummary) async throws -> CheckOutPlan {
        let host = pullRequest.url.host() ?? accounts.selection?.host ?? "github.com"
        for repository in repositories.repositories {
            let info: RepositoryInfo
            if let known = self.repository(repository).info {
                info = known
            } else if let inspected = try? await git.inspect(URL(fileURLWithPath: repository.path)) {
                info = inspected
            } else {
                continue
            }
            let match = info.remotes.first { remote in
                remote.gitHub.map { $0.host == host && $0.fullName.lowercased() == pullRequest.repository.lowercased() } ?? false
            }
            if let remote = match {
                let directory = worktreeRoot
                    .appending(path: pullRequest.repository.replacingOccurrences(of: "/", with: "-"), directoryHint: .isDirectory)
                    .appending(path: "pr-\(pullRequest.number)", directoryHint: .isDirectory)
                return CheckOutPlan(repository: info.repository, remote: remote.name, number: pullRequest.number, directory: directory)
            }
        }
        throw WorktreeError.noLocalClone(repository: pullRequest.repository)
    }

    /// Runs the plan: fetches the pull request's head and checks it out, detached, in the app's worktree folder.
    public func checkOut(_ plan: CheckOutPlan) async throws -> URL {
        let started = ContinuousClock.now
        try FileManager.default.createDirectory(at: plan.directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        let commit = try await git.fetchPullRequest(plan.number, from: plan.remote, in: plan.repository)
        try await git.checkOutWorktree(at: plan.directory.path, commit: commit, in: plan.repository)
        log.notice("worktree: checked out a pull request in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        await histories[plan.repository]?.refreshWorktrees()
        return plan.directory
    }
}

extension RepositoryStore {
    /// The command "Optimize…" runs, named in its confirmation.
    public var optimizeCommand: String {
        Git.commandLine(["commit-graph", "write", "--reachable"] + (isTreeless ? [] : ["--changed-paths"]))
    }

    /// Re-reads the worktrees the app made for pull requests of this repository.
    public func refreshWorktrees() async {
        guard let worktreeRoot else { return }
        let root = Git.resolved(worktreeRoot.path) + "/"
        worktrees = ((try? await git.worktrees(in: info?.repository ?? repository)) ?? []).filter { $0.path.hasPrefix(root) }
    }

    /// Removes one of the app's worktrees, uncommitted changes and all.
    public func removeWorktree(_ worktree: Worktree) async {
        do {
            try await git.removeWorktree(at: worktree.path, in: info?.repository ?? repository)
            log.notice("worktree: removed one")
        } catch {
            self.error = error.localizedDescription
        }
        await refreshWorktrees()
    }

    /// Writes a commit-graph, then reloads the history, which is then much faster on a large repository.
    public func optimize() async {
        isOptimizing = true
        defer { isOptimizing = false }
        let started = ContinuousClock.now
        do {
            try await git.writeCommitGraph(info?.repository ?? repository, changedPaths: !isTreeless)
            log.notice("repository: wrote a commit-graph in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
