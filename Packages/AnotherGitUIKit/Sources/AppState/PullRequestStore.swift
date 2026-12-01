import Foundation
import GitHubAPI
import Observation

/// One pull request's detail. The inbox row is enough for the header, so it shows at once;
/// the full detail loads behind it and stays cached while the app runs.
@MainActor
@Observable
public final class PullRequestStore {
    public let summary: PullRequestSummary
    public private(set) var detail: PullRequestDetail?
    public private(set) var errorMessage: String?
    public private(set) var isLoading = false

    @ObservationIgnored private let fetch: @Sendable () async throws -> PullRequestDetail

    public init(summary: PullRequestSummary, fetch: @escaping @Sendable () async throws -> PullRequestDetail) {
        self.summary = summary
        self.fetch = fetch
    }

    public func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let started = ContinuousClock.now
        do {
            detail = try await fetch()
            errorMessage = nil
            log.notice("pull-request: loaded files=\(self.detail?.fileCount ?? 0, privacy: .public) threads=\(self.detail?.threadCount ?? 0, privacy: .public) checks=\(self.detail?.checks.count ?? 0, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
