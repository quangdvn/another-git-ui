import Foundation
import GitEngine

/// Release notes for a range (M8): its pull requests and commits grouped by Conventional Commit type, with links and
/// authors, as Markdown to copy. Nothing is published.
public struct ReleaseNotes: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public var section: Section
        public var scope: String?
        public var text: String
        public var pullRequest: Int?
        public var commit: String
        public var author: String
    }

    public enum Section: String, CaseIterable, Sendable {
        case breaking = "Breaking changes"
        case features = "Features"
        case fixes = "Fixes"
        case performance = "Performance"
        case refactoring = "Refactoring"
        case documentation = "Documentation"
        case tests = "Tests"
        case build = "Build and CI"
        case chores = "Chores"
        case reverts = "Reverts"
        case other = "Other changes"

        init(type: String) {
            self = switch type {
            case "feat": .features
            case "fix": .fixes
            case "perf": .performance
            case "refactor": .refactoring
            case "docs": .documentation
            case "test", "tests": .tests
            case "build", "ci": .build
            case "chore", "style": .chores
            case "revert": .reverts
            default: .other
            }
        }
    }

    public var entries: [Entry]
    public var markdown: String

    /// `commits` newest first, as `Git.releaseCommits` reads them. `gitHub` links the pull requests and commits.
    public init(_ commits: [ReleaseCommit], base: String, head: String, gitHub: GitHubRepository?, isTruncated: Bool = false) {
        entries = commits.compactMap(Self.entry)
        var lines = ["## \(head)", "", "Changes since \(base)."]
        for section in Section.allCases {
            let shown = entries.filter { $0.section == section }
            guard !shown.isEmpty else { continue }
            lines += ["", "### \(section.rawValue)", ""]
            lines += shown.map { Self.line($0, gitHub: gitHub) }
        }
        if entries.isEmpty {
            lines += ["", "Nothing to list."]
        }
        if isTruncated {
            lines += ["", commits.count == 1 ? "Only the newest commit is listed." : "Only the newest \(commits.count.formatted()) commits are listed."]
        }
        markdown = lines.joined(separator: "\n") + "\n"
    }

    /// GitHub's "Merge pull request #N from …" with the pull request's title as its body's first line, or a
    /// trailing `(#N)`, as squash commits and GitHub's "pull request title" merges have. A merge that brings in the
    /// base isn't listed; any other merge is, under its own subject.
    static func entry(_ commit: ReleaseCommit) -> Entry? {
        guard !commit.mergesBase else { return nil }
        var text = commit.subject
        var pullRequest: Int?
        if commit.isMerge, let match = text.firstMatch(of: /^Merge pull request #(\d+) from (\S+)/) {
            pullRequest = Int(match.1)
            // `isNewline` splits `\r\n` too, a single Character in Swift.
            text = commit.body.split(whereSeparator: \.isNewline).first.map(String.init) ?? String(match.2)
        }
        if pullRequest == nil, let match = text.firstMatch(of: /\s*\(#(\d+)\)$/) {
            pullRequest = Int(match.1)
            text.removeSubrange(match.range)
        }
        var section = Section.other
        var scope: String?
        // Only a known type, `!` or `BREAKING:` is taken off; `http: fix keep-alive` stays whole.
        if let match = text.firstMatch(of: /^([A-Za-z]+)(?:\(([^)]+)\))?(!)?:\s+(.+)$/) {
            let type = match.1.lowercased()
            let known = type == "breaking" ? Section.breaking : Section(type: type)
            if known != .other || match.3 != nil {
                section = match.3 != nil ? .breaking : known
                scope = match.2.map(String.init)
                text = String(match.4)
            }
        }
        if !commit.isMerge && commit.body.contains("BREAKING CHANGE:") {
            section = .breaking
        }
        return Entry(section: section, scope: scope, text: text, pullRequest: pullRequest, commit: commit.id, author: commit.author)
    }

    /// `- **scope:** text ([#118](…)) by Ada`, or with the commit's short ID when there's no pull request.
    static func line(_ entry: Entry, gitHub: GitHubRepository?) -> String {
        let scope = entry.scope.map { "**\($0):** " } ?? ""
        let link: String
        if let number = entry.pullRequest {
            link = gitHub.map { "[#\(number)](https://\($0.host)/\($0.owner)/\($0.name)/pull/\(number))" } ?? "#\(number)"
        } else {
            let short = String(entry.commit.prefix(7))
            link = gitHub.map { "[\(short)](https://\($0.host)/\($0.owner)/\($0.name)/commit/\(entry.commit))" } ?? short
        }
        return "- \(scope)\(entry.text) (\(link)) by \(entry.author)"
    }
}

extension CompareStore {
    /// Release notes for the head's commits the base lacks.
    public func releaseNotes(gitHub: GitHubRepository?) async throws -> ReleaseNotes {
        guard let base, let head else {
            throw GitError.failed(command: "log", message: "Choose a base and a head first.")
        }
        let read = try await git.releaseCommits(base: base, head: head, in: repository)
        return ReleaseNotes(read.commits, base: base.name, head: head.name, gitHub: gitHub, isTruncated: read.isTruncated)
    }
}
