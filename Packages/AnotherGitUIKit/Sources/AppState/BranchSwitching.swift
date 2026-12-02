import Foundation
import GitEngine

/// Why a branch switch didn't happen (CR-09).
public enum BranchSwitchProblem: Sendable, Equatable {
    /// Tracked files have uncommitted changes, so nothing was switched.
    case uncommittedChanges(branch: String)
    /// git refused; its message says why.
    case failed(branch: String, message: String)
}

extension RepositoryStore {
    /// Re-reads the branches for the header's menu. A bare repository has no worktree to switch.
    func refreshBranches() async {
        guard let info, !info.repository.isBare else {
            branches = nil
            return
        }
        branches = try? await git.branches(in: info.repository)
    }

    /// Switches to the branch the user picked in the header's menu (CR-09), then reloads HEAD, the refs and the history.
    /// While tracked files have uncommitted changes it doesn't switch at all, and it never forces or discards.
    public func switchBranch(to ref: Ref) async {
        guard let info, !info.repository.isBare, !isSwitching, !isLoading else { return }
        isSwitching = true
        defer { isSwitching = false }
        let kind = ref.kind == .remoteBranch ? "remote" : "local"
        do {
            if try await git.hasTrackedChanges(in: info.repository) {
                switchProblem = .uncommittedChanges(branch: ref.name)
                log.notice("branches: didn't switch, tracked files have changes")
                return
            }
            try await git.switchBranch(to: ref, in: info.repository)
            log.notice("branches: switched to a \(kind, privacy: .public) branch")
        } catch {
            switchProblem = .failed(branch: ref.name, message: error.localizedDescription)
            log.error("branches: switching to a \(kind, privacy: .public) branch failed")
        }
        await load()
    }
}
