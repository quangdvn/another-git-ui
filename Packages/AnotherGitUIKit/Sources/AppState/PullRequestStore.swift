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
    /// The changed files with parsed patches, loaded when the Files tab first opens.
    public private(set) var files: [PullRequestFile]?
    public private(set) var filesError: String?
    public private(set) var isLoadingFiles = false

    @ObservationIgnored private let fetch: @Sendable () async throws -> PullRequestDetail
    @ObservationIgnored private let fetchFiles: @Sendable () async throws -> [PullRequestFile]

    public init(
        summary: PullRequestSummary,
        fetch: @escaping @Sendable () async throws -> PullRequestDetail,
        fetchFiles: @escaping @Sendable () async throws -> [PullRequestFile]
    ) {
        self.summary = summary
        self.fetch = fetch
        self.fetchFiles = fetchFiles
    }

    public func loadFiles() async {
        guard !isLoadingFiles else { return }
        isLoadingFiles = true
        defer { isLoadingFiles = false }
        let started = ContinuousClock.now
        do {
            let files = try await fetchFiles()
            self.files = files
            filesError = nil
            let lines = files.reduce(0) { $0 + ($1.hunks?.reduce(0) { $0 + $1.lines.count } ?? 0) }
            log.notice("pull-request: files=\(files.count, privacy: .public) diff-lines=\(lines, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            filesError = error.localizedDescription
        }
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
