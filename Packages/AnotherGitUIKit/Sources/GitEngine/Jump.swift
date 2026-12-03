import Foundation

/// Where the graph can jump (M7): HEAD, its upstream, where it branched from the default branch, a revision the user
/// typed, or a date.
public enum JumpTarget: Sendable, Equatable {
    case head
    case upstream
    case mergeBase
    /// A SHA, branch, tag or other revision, as typed.
    case revision(String)
    /// The newest commit made by then.
    case date(Date)

    /// What the jump field's text names: `2026-12-01` is the end of that day in `calendar`'s time zone, anything else a
    /// revision. Nil for nothing, or for text that can't be one revision, such as an option.
    public init?(text: String, calendar: Calendar = .current) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let end = Self.endOfDay(text, calendar: calendar) {
            self = .date(end)
            return
        }
        guard !text.isEmpty, !text.hasPrefix("-"),
              !text.unicodeScalars.contains(where: { $0.properties.isWhitespace || $0.value < 0x20 || $0.value == 0x7F })
        else {
            return nil
        }
        self = .revision(text)
    }

    /// The last second of `yyyy-MM-dd`; nil for anything else, including a day the month doesn't have.
    static func endOfDay(_ text: String, calendar: Calendar) -> Date? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let start = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.month, from: start) == month, calendar.component(.day, from: start) == day,
              let next = calendar.date(byAdding: .day, value: 1, to: start)
        else {
            return nil
        }
        return next.addingTimeInterval(-1)
    }
}

extension Git {
    /// The commit `target` names, or nil when there's none: an unborn HEAD, no upstream, no default branch or no shared
    /// history with it, an unknown revision, or nothing made by that date in `walk` (by default every branch).
    public func commit(for target: JumpTarget, in info: RepositoryInfo, walk: [String]? = nil) async throws -> String? {
        let repository = info.repository
        if case .unborn = info.head, target == .head || target == .upstream || target == .mergeBase {
            return nil
        }
        switch target {
        case .head:
            return try await verify("HEAD", in: repository)
        case .upstream:
            return try await verify("@{upstream}", in: repository)
        case .mergeBase:
            guard let base = try await defaultBranchRef(in: repository) else { return nil }
            // Exit 1: the two histories share no commit.
            return Self.firstLine(try await run(["merge-base", "HEAD", base], in: repository, allowedExits: [1]).stdoutText)
        case .revision(let text):
            return try await verify("\(text)^{commit}", in: repository)
        case .date(let date):
            return Self.firstLine(try await run(["rev-list", "-1", "--before=\(Int(date.timeIntervalSince1970)) +0000"] + (walk ?? Self.walk(info)), in: repository).stdoutText)
        }
    }

    /// Where `commitID` comes in `walk` (by default every branch), the order of `log`'s pages, or nil when the walk
    /// doesn't reach it. It stops at the commit; the whole of git/git's walk takes 374 ms with a commit-graph.
    public func position(of commitID: String, in info: RepositoryInfo, walk: [String]? = nil) async throws -> Int? {
        var index = 0
        for try await line in stream(["rev-list", "--topo-order"] + (walk ?? Self.walk(info)), in: info.repository, timeout: .seconds(60)) {
            if line == commitID {
                return index
            }
            index += 1
        }
        return nil
    }

    /// The default branch's short name for labels, such as `origin/main`: the remote's `origin/HEAD`, else a local
    /// `main` or `master`.
    public func defaultBranchName(in repository: Repository) async -> String? {
        guard let ref = try? await defaultBranchRef(in: repository) else { return nil }
        for prefix in ["refs/remotes/", "refs/heads/"] where ref.hasPrefix(prefix) {
            return String(ref.dropFirst(prefix.count))
        }
        return ref
    }

    /// Whether `remote` has a branch called `branch` here, as after a fetch.
    public func hasRemoteBranch(_ branch: String, on remote: String, in repository: Repository) async -> Bool {
        (try? await verify("refs/remotes/\(remote)/\(branch)", in: repository)) != nil
    }

    /// The default branch's full ref name.
    func defaultBranchRef(in repository: Repository) async throws -> String? {
        if let remote = Self.firstLine(try await run(["symbolic-ref", "-q", "refs/remotes/origin/HEAD"], in: repository, allowedExits: [1]).stdoutText) {
            return remote
        }
        for name in ["refs/heads/main", "refs/heads/master"] where try await verify(name, in: repository) != nil {
            return name
        }
        return nil
    }

    /// The refs the graph walks, as in `log(_:)`: branches and remote branches, and HEAD when it's detached.
    public static func allWalk(_ info: RepositoryInfo) -> [String] {
        walk(info)
    }

    static func walk(_ info: RepositoryInfo) -> [String] {
        ["--branches", "--remotes"] + (isDetached(info.head) ? ["HEAD"] : []) + ["--"]
    }

    /// The object `revision` names, or nil. `--end-of-options` keeps typed text from being read as an option.
    func verify(_ revision: String, in repository: Repository) async throws -> String? {
        Self.firstLine(try await run(["rev-parse", "-q", "--verify", "--end-of-options", revision], in: repository, allowedExits: [1]).stdoutText)
    }

    static func firstLine(_ text: String) -> String? {
        let line = text.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return line.isEmpty ? nil : line
    }
}
