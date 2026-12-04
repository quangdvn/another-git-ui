import Foundation
import GitHubAPI

/// What changed in a pull request since the viewer's last review (M9).
public enum ChangesSinceReview: Sendable, Equatable {
    /// The files, and whether the base was merged in since; if it was, its own changes to these files show too.
    case files([PullRequestFile], baseMerged: Bool)
    /// They can't be told apart from the rest, so the Files tab stays on all changes and says why.
    case unavailable(Unavailable)

    public enum Unavailable: Sendable, Equatable {
        /// The branch was rewritten since the review, or the reviewed commit isn't among the pull request's.
        case rewritten
        /// The comparison stopped at GitHub's 300 files, leaving some of them out.
        case tooManyFiles
        /// GitHub listed as many commits as it lists, so some may be missing.
        case tooManyCommits
    }

    /// Works it out from the pull request's commits and the comparison from the reviewed commit to the head. The
    /// review saw the reviewed commit and its ancestors; every other commit of the pull request came since. GitHub lists
    /// commits by date, so one merged in from another branch can come before the reviewed one in the list.
    ///
    /// One of those with a parent that's neither the pull request's nor one the review saw brings in the base's changes:
    /// a merge of the base, as GitHub's Update branch makes, or a side line started from a newer base. Then only the
    /// files the other commits changed are kept: `filesOf` reads each one's, which comes 300 files to a page like a
    /// comparison. A merge of the pull request's own commits, as `git pull` makes, brings nothing else.
    ///
    /// GitHub lists only the newest 250 commits, so a full list may leave out the reviewed commit or, before it, some of
    /// those that came since.
    static func make(
        reviewed: String, commits: [PullRequestCommit], comparison: GitHubComparison,
        filesOf: @Sendable (String) async throws -> [String]
    ) async throws -> ChangesSinceReview {
        guard comparison.status == .ahead || comparison.status == .identical else {
            return .unavailable(.rewritten)
        }
        let isListFull = commits.count >= PullRequestCommit.listLimit
        guard commits.contains(where: { $0.sha == reviewed }) else {
            return .unavailable(isListFull ? .tooManyCommits : .rewritten)
        }
        let parents = Dictionary(commits.map { ($0.sha, $0.parents) }) { first, _ in first }
        var seen: Set<String> = []
        var walk = [reviewed]
        while let sha = walk.popLast() {
            if seen.insert(sha).inserted {
                walk += parents[sha] ?? []
            }
        }
        let since = commits.filter { !seen.contains($0.sha) }
        let isCut = comparison.files.count >= GitHubComparison.fileLimit
        let listed = Set(commits.map(\.sha))
        guard since.contains(where: { $0.parents.contains { !listed.contains($0) && !seen.contains($0) } }) else {
            return isCut ? .unavailable(.tooManyFiles) : .files(comparison.files, baseMerged: false)
        }
        if isListFull {
            return .unavailable(.tooManyCommits)
        }
        var own = Set<String>()
        for commit in since where commit.parentCount < 2 {
            let files = try await filesOf(commit.sha)
            if files.count >= GitHubComparison.fileLimit {
                return .unavailable(.tooManyFiles)
            }
            own.formUnion(files)
        }
        // A file the merge renamed is listed under its new name, with the author's under its old one.
        let isOwn = { (file: PullRequestFile) in own.contains(file.path) || file.previousPath.map(own.contains) == true }
        if isCut {
            let paths = Set(comparison.files.flatMap { [$0.path] + ($0.previousPath.map { [$0] } ?? []) })
            if !own.isSubset(of: paths) {
                return .unavailable(.tooManyFiles)
            }
        }
        return .files(comparison.files.filter(isOwn), baseMerged: true)
    }
}

extension PullRequestStore {
    /// The commit the viewer last reviewed, when the head has moved on from it: what "Since my review" starts from.
    public var reviewedCommit: String? {
        guard let detail, let review = detail.viewerLatestReview, review.state != "PENDING",
              let commit = review.commit, commit != detail.headOid else { return nil }
        return commit
    }

    /// When the viewer last reviewed it.
    public var reviewedAt: Date? {
        reviewedCommit == nil ? nil : detail?.viewerLatestReview?.submittedAt
    }
}
