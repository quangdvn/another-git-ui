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

/// A GitHub Actions workflow run (`GET …/actions/runs/{id}`), for its graph in the app (CR-20).
public struct WorkflowRun: Sendable, Equatable, Identifiable {
    public var id: Int
    /// The workflow's name, such as "CI".
    public var name: String
    /// What the run is about, such as the commit's or pull request's title.
    public var title: String
    public var number: Int
    public var attempt: Int
    public var event: String
    public var status: WorkflowJob.Status
    public var conclusion: String?
    public var branch: String?
    public var headSHA: String
    /// The workflow file, such as `.github/workflows/ci.yml`. Dynamic workflows (CodeQL's default setup) have a
    /// path that isn't a file.
    public var path: String
    public var url: URL?
    public var startedAt: Date?
    public var updatedAt: Date?

    public init(
        id: Int, name: String, title: String = "", number: Int = 1, attempt: Int = 1, event: String = "push",
        status: WorkflowJob.Status, conclusion: String? = nil, branch: String? = nil, headSHA: String = "",
        path: String = "", url: URL? = nil, startedAt: Date? = nil, updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.title = title
        self.number = number
        self.attempt = attempt
        self.event = event
        self.status = status
        self.conclusion = conclusion
        self.branch = branch
        self.headSHA = headSHA
        self.path = path
        self.url = url
        self.startedAt = startedAt
        self.updatedAt = updatedAt
    }

    public var isFinished: Bool { status == .completed }
}

extension WorkflowRun: Decodable {
    private struct Payload: Decodable {
        var id: Int
        var name: String?
        var display_title: String?
        var run_number: Int
        var run_attempt: Int?
        var event: String
        var status: String
        var conclusion: String?
        var head_branch: String?
        var head_sha: String
        var path: String
        var html_url: URL?
        var run_started_at: Date?
        var updated_at: Date?
    }

    public init(from decoder: any Decoder) throws {
        let run = try Payload(from: decoder)
        self.init(
            id: run.id, name: run.name ?? "Workflow", title: run.display_title ?? "", number: run.run_number,
            attempt: run.run_attempt ?? 1, event: run.event, status: WorkflowJob.Status(rawValue: run.status) ?? .pending,
            conclusion: run.conclusion, branch: run.head_branch, headSHA: run.head_sha, path: run.path,
            url: run.html_url, startedAt: run.run_started_at, updatedAt: run.updated_at
        )
    }
}

extension GitHubClient {
    /// A workflow run. Its ETag makes an unchanged answer free, so a running workflow can be followed.
    public func workflowRun(repository: String, id: Int) async throws -> WorkflowRun {
        let response = try await get("/repos/\(repository)/actions/runs/\(id)")
        do {
            return try Self.decoder.decode(WorkflowRun.self, from: response.body)
        } catch {
            throw GitHubError.decoding(String(describing: error))
        }
    }

    /// Every job of a run's latest attempt, 100 a page (vercel/next.js's `build_and_test.yml` ran 109). Each page
    /// has its own ETag, so following a running workflow costs nothing while it doesn't change.
    public func workflowJobs(repository: String, runID: Int) async throws -> [WorkflowJob] {
        struct Page: Decodable {
            var total_count: Int
            var jobs: [WorkflowJob]
        }
        var jobs: [WorkflowJob] = []
        for page in 1...10 {
            let response = try await get(
                "/repos/\(repository)/actions/runs/\(runID)/jobs",
                query: [URLQueryItem(name: "per_page", value: "100"), URLQueryItem(name: "page", value: String(page))]
            )
            let decoded: Page
            do {
                decoded = try Self.decoder.decode(Page.self, from: response.body)
            } catch {
                throw GitHubError.decoding(String(describing: error))
            }
            jobs += decoded.jobs
            if decoded.jobs.count < 100 || jobs.count >= decoded.total_count {
                break
            }
        }
        return jobs
    }

    /// A workflow file's text at a commit, or nil when there's no such file there: a dynamic workflow, or one that
    /// moved or was deleted.
    public func workflowFile(repository: String, path: String, ref: String) async throws -> String? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains(".."),
              ref.allSatisfy({ $0.isHexDigit })
        else {
            return nil
        }
        struct Contents: Decodable {
            var content: String?
            var encoding: String?
        }
        let response: RESTResponse
        do {
            response = try await get("/repos/\(repository)/contents/\(path)", query: [URLQueryItem(name: "ref", value: ref)])
        } catch GitHubError.http(404, _) {
            return nil
        }
        guard let contents = try? JSONDecoder().decode(Contents.self, from: response.body), contents.encoding == "base64",
              let base64 = contents.content,
              let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters)
        else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }
}
