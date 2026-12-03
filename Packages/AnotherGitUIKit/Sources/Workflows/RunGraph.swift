import Foundation
import GitHubAPI

/// A workflow run laid out as GitHub draws it (CR-20): jobs in columns by how far down the `needs:` chain they are,
/// with each job's state from the API. Without the workflow file, the jobs are one column, without lines.
public struct RunGraph: Sendable, Equatable {
    public struct Node: Sendable, Equatable, Identifiable {
        /// The workflow's job ID, or `api:<id>` for a job the file doesn't list.
        public var id: String
        public var title: String
        /// The API's jobs behind the node: one, several for a matrix or a called workflow, or none while it hasn't
        /// started yet (then it's Pending).
        public var jobs: [WorkflowJob]
        /// The nodes this one needs.
        public var needs: [String]
        public var column: Int
        /// A matrix or a called workflow: one box listing its jobs.
        public var isGroup: Bool

        public var state: JobState {
            jobs.isEmpty ? .pending : JobState.combined(jobs.map(JobState.init))
        }
    }

    public var columns: [[Node]]
    /// False when the file couldn't be read: the jobs are shown as a list.
    public var hasEdges: Bool

    public var nodes: [Node] { columns.flatMap { $0 } }

    public init(columns: [[Node]], hasEdges: Bool) {
        self.columns = columns
        self.hasEdges = hasEdges
    }

    public static func make(file: WorkflowFile?, jobs: [WorkflowJob]) -> RunGraph {
        guard let file, !file.jobs.isEmpty else {
            let nodes = jobs.map { Node(id: "api:\($0.id)", title: $0.name, jobs: [$0], needs: [], column: 0, isGroup: false) }
            return RunGraph(columns: nodes.isEmpty ? [] : [nodes], hasEdges: false)
        }
        var owned: [String: [WorkflowJob]] = [:]
        var unmatched: [WorkflowJob] = []
        for job in jobs {
            if let owner = owner(of: job.name, among: file.jobs) {
                owned[owner, default: []].append(job)
            } else {
                unmatched.append(job)
            }
        }
        let known = Set(file.jobs.map(\.id))
        var levels: [String: Int] = [:]
        func level(_ id: String, visiting: Set<String> = []) -> Int {
            if let cached = levels[id] { return cached }
            guard let job = file.jobs.first(where: { $0.id == id }), !visiting.contains(id) else { return 0 }
            let needs = job.needs.filter(known.contains)
            let result = needs.isEmpty ? 0 : 1 + (needs.map { level($0, visiting: visiting.union([id])) }.max() ?? 0)
            levels[id] = result
            return result
        }
        var nodes = file.jobs.map { job in
            Node(
                id: job.id, title: job.title, jobs: owned[job.id] ?? [], needs: job.needs.filter(known.contains),
                column: level(job.id), isGroup: job.hasMatrix || job.uses != nil || (owned[job.id]?.count ?? 0) > 1
            )
        }
        nodes += unmatched.map { Node(id: "api:\($0.id)", title: $0.name, jobs: [$0], needs: [], column: 0, isGroup: false) }
        let width = (nodes.map(\.column).max() ?? -1) + 1
        let columns = (0..<width).map { column in nodes.filter { $0.column == column } }
        return RunGraph(columns: columns, hasEdges: true)
    }

    /// Which of the file's jobs an API job belongs to. GitHub names it after the job's `name:` or ID, adds
    /// ` (values)` for a matrix and ` / <called job>` for a reusable workflow, and evaluates expressions in `name:`.
    static func owner(of name: String, among jobs: [WorkflowFile.Job]) -> String? {
        if let exact = jobs.first(where: { $0.title == name }) {
            return exact.id
        }
        for job in jobs where job.title.contains("${{") {
            if let pattern = expressionPattern(job.title), name.wholeMatch(of: pattern) != nil {
                return job.id
            }
        }
        // The longest title first, so `build-docs (x)` isn't taken by `build`.
        for job in jobs.sorted(by: { $0.title.count > $1.title.count }) {
            if name.hasPrefix(job.title + " (") || name.hasPrefix(job.title + " / ") {
                return job.id
            }
        }
        return nil
    }

    /// `Build ${{ matrix.os }}` as a pattern where each expression matches any text, even none.
    private static func expressionPattern(_ title: String) -> Regex<AnyRegexOutput>? {
        var pattern = ""
        var rest = Substring(title)
        while let start = rest.range(of: "${{") {
            pattern += NSRegularExpression.escapedPattern(for: String(rest[..<start.lowerBound]))
            guard let end = rest[start.upperBound...].range(of: "}}") else { return nil }
            // An expression can come out empty, as `${{ matrix.x && 'x, ' || '' }}` does.
            pattern += ".*?"
            rest = rest[end.upperBound...]
        }
        pattern += NSRegularExpression.escapedPattern(for: String(rest))
        // A job that calls a reusable workflow adds ` / <called job>`, after any matrix values.
        return try? Regex(pattern + "(?: / .+)?")
    }
}

/// A job's state as the graph shows it.
public enum JobState: String, Sendable, Equatable, CaseIterable {
    case failed, running, waiting, queued, pending, cancelled, succeeded, skipped

    public init(_ job: WorkflowJob) {
        switch job.status {
        case .inProgress: self = .running
        case .waiting: self = .waiting
        case .queued, .requested: self = .queued
        case .pending: self = .pending
        case .completed:
            switch job.conclusion {
            case "success": self = .succeeded
            case "skipped", "neutral", "stale": self = .skipped
            case "cancelled": self = .cancelled
            default: self = .failed
            }
        }
    }

    /// A group's state: the one that needs attention first, in the order of the cases.
    static func combined(_ states: [JobState]) -> JobState {
        allCases.first(where: states.contains) ?? .pending
    }
}
