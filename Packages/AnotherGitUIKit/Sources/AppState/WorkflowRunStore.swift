import Foundation
import GitHubAPI
import Observation
import Workflows

/// One workflow run in the app (CR-20): its graph, from the workflow file and the API's jobs, kept current while the
/// run goes on, and the selected job's log, cut by step, once that job has finished.
@MainActor
@Observable
public final class WorkflowRunStore: Identifiable {
    public let repository: String
    public nonisolated let runID: Int
    public nonisolated var id: Int { runID }
    public private(set) var run: WorkflowRun?
    public private(set) var jobs: [WorkflowJob] = []
    public private(set) var graph: RunGraph?
    public private(set) var errorMessage: String?
    public private(set) var selectedJobID: Int?
    public private(set) var log: JobLog?
    public private(set) var logError: String?

    public var selectedJob: WorkflowJob? {
        jobs.first { $0.id == selectedJobID }
    }

    @ObservationIgnored private let client: GitHubClient
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    /// Read once: the file at the run's commit doesn't change. Nil inside means it couldn't be read or parsed.
    @ObservationIgnored private var file: WorkflowFile??

    public init(
        repository: String,
        runID: Int,
        selecting jobID: Int? = nil,
        client: GitHubClient,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.repository = repository
        self.runID = runID
        self.selectedJobID = jobID
        self.client = client
        self.sleep = sleep
    }

    /// Loads the run, then refreshes it every 5 s until it finishes. Ends when the view's task is cancelled.
    /// Unchanged answers are 304s, which cost no rate limit.
    public func follow() async {
        var reads = 0
        while !Task.isCancelled {
            await refresh()
            reads += 1
            if run?.isFinished == true {
                AppState.log.notice("actions: followed a run to its end: \(reads, privacy: .public) reads")
                return
            }
            if errorMessage != nil && run == nil {
                return
            }
            do { try await sleep(.seconds(5)) } catch { break }
        }
        AppState.log.notice("actions: stopped following a run while it went on: \(reads, privacy: .public) reads")
    }

    func refresh() async {
        do {
            async let run = client.workflowRun(repository: repository, id: runID)
            async let jobs = client.workflowJobs(repository: repository, runID: runID)
            let (loadedRun, loadedJobs) = try await (run, jobs)
            if file == nil {
                let text = try? await client.workflowFile(repository: repository, path: loadedRun.path, ref: loadedRun.headSHA)
                file = .some(text.flatMap { $0 }.flatMap(WorkflowFile.parse))
            }
            self.run = loadedRun
            self.jobs = loadedJobs
            graph = RunGraph.make(file: file ?? nil, jobs: loadedJobs)
            errorMessage = nil
            if selectedJob == nil {
                selectedJobID = (loadedJobs.first { JobState($0) == .failed } ?? loadedJobs.first { JobState($0) == .running } ?? loadedJobs.first)?.id
            }
            await loadLogIfNeeded()
        } catch is CancellationError {
        } catch {
            AppState.log.error("actions: reading a run failed: \(String(describing: error), privacy: .private)")
            errorMessage = error.localizedDescription
        }
    }

    public func select(_ jobID: Int) async {
        guard jobID != selectedJobID else { return }
        selectedJobID = jobID
        log = nil
        logError = nil
        await loadLogIfNeeded()
    }

    /// The selected job's log, once it's finished: before that, it doesn't exist (BF-19).
    private func loadLogIfNeeded() async {
        guard let job = selectedJob, job.isFinished, log?.jobID != job.id else { return }
        do {
            let text = try await client.jobLog(repository: repository, jobID: job.id)
            guard selectedJobID == job.id else { return }
            log = JobLog.cut(text, jobID: job.id, steps: job.steps)
            logError = nil
        } catch is CancellationError {
        } catch {
            AppState.log.error("actions: reading a job's log failed: \(String(describing: error), privacy: .private)")
            logError = error.localizedDescription
        }
    }
}
