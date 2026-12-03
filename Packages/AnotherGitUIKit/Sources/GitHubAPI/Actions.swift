import Foundation

/// A GitHub Actions job and its steps (`GET …/actions/jobs/{id}`).
public struct WorkflowJob: Sendable, Equatable, Identifiable {
    /// Where the job or step is. Anything GitHub adds later reads as `pending`.
    public enum Status: String, Sendable {
        case queued, inProgress = "in_progress", completed, waiting, requested, pending
    }

    public struct Step: Sendable, Equatable, Identifiable {
        public var number: Int
        public var name: String
        public var status: Status
        /// `success`, `failure`, `cancelled`, `skipped`, … once completed.
        public var conclusion: String?
        public var startedAt: Date?
        public var completedAt: Date?

        public var id: Int { number }

        public init(number: Int, name: String, status: Status, conclusion: String? = nil, startedAt: Date? = nil, completedAt: Date? = nil) {
            self.number = number
            self.name = name
            self.status = status
            self.conclusion = conclusion
            self.startedAt = startedAt
            self.completedAt = completedAt
        }

        public var outcome: PullRequestDetail.Check.Outcome {
            WorkflowJob.outcome(status, conclusion)
        }
    }

    public var id: Int
    public var runID: Int?
    public var name: String
    public var status: Status
    public var conclusion: String?
    public var startedAt: Date?
    public var completedAt: Date?
    public var steps: [Step]
    public var url: URL?

    public init(
        id: Int, runID: Int? = nil, name: String, status: Status, conclusion: String? = nil,
        startedAt: Date? = nil, completedAt: Date? = nil, steps: [Step] = [], url: URL? = nil
    ) {
        self.id = id
        self.runID = runID
        self.name = name
        self.status = status
        self.conclusion = conclusion
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.steps = steps
        self.url = url
    }

    /// Its log exists only once it's completed (BF-19).
    public var isFinished: Bool { status == .completed }

    public var outcome: PullRequestDetail.Check.Outcome {
        Self.outcome(status, conclusion)
    }

    static func outcome(_ status: Status, _ conclusion: String?) -> PullRequestDetail.Check.Outcome {
        guard status == .completed else { return .pending }
        return switch conclusion {
        case "success": .success
        case "neutral": .neutral
        case "skipped", "stale": .skipped
        default: .failure
        }
    }
}

extension WorkflowJob: Decodable {
    private struct Payload: Decodable {
        struct Step: Decodable {
            var number: Int
            var name: String
            var status: String
            var conclusion: String?
            var started_at: Date?
            var completed_at: Date?
        }
        var id: Int
        var run_id: Int?
        var name: String
        var status: String
        var conclusion: String?
        var started_at: Date?
        var completed_at: Date?
        var html_url: URL?
        var steps: [Step]?
    }

    public init(from decoder: any Decoder) throws {
        let job = try Payload(from: decoder)
        self.init(
            id: job.id, runID: job.run_id, name: job.name, status: Status(rawValue: job.status) ?? .pending,
            conclusion: job.conclusion, startedAt: job.started_at, completedAt: job.completed_at,
            steps: (job.steps ?? []).map {
                Step(number: $0.number, name: $0.name, status: Status(rawValue: $0.status) ?? .pending,
                     conclusion: $0.conclusion, startedAt: $0.started_at, completedAt: $0.completed_at)
            },
            url: job.html_url
        )
    }
}

extension GitHubClient {
    /// An Actions job's state and steps. Its ETag makes an unchanged answer free, so a running job can be followed.
    public func job(repository: String, id: Int) async throws -> WorkflowJob {
        let response = try await get("/repos/\(repository)/actions/jobs/\(id)")
        do {
            return try Self.decoder.decode(WorkflowJob.self, from: response.body)
        } catch {
            throw GitHubError.decoding(String(describing: error))
        }
    }
}
