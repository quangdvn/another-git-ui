import AppKit
import Foundation
import GitHubAPI
import SwiftUI
import Testing
@testable import AppUI

@MainActor
@Suite struct JobLogTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let job = WorkflowJob(id: 1, runID: 7, name: "build-and-test", status: .inProgress, startedAt: start, steps: [
        .init(number: 1, name: "Set up job", status: .completed, conclusion: "success", startedAt: start, completedAt: start + 4),
        .init(number: 2, name: "Run actions/checkout", status: .completed, conclusion: "success", startedAt: start + 4, completedAt: start + 9),
        .init(number: 3, name: "Test the package", status: .inProgress, startedAt: start + 9),
        .init(number: 4, name: "Build the app", status: .queued),
    ])

    /// BF-19: a running job shows its steps until its log exists.
    @Test func aRunningJobsStepsRenderInLightAndDark() throws {
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = JobStepsList(job: Self.job, now: Self.start + 133)
                .padding(16)
                .frame(width: 560)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 560, appearance: appearance, name: "job-steps-running-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func aRunningStepCountsUpToNow() {
        #expect(JobStepsList.seconds(of: Self.job.steps[1], now: Self.start + 133) == 5)
        #expect(JobStepsList.seconds(of: Self.job.steps[2], now: Self.start + 133) == 124)
        #expect(JobStepsList.seconds(of: Self.job.steps[3], now: Self.start + 133) == nil)
    }

    @Test func problemsSayWhatToDo() {
        let sso = URL(string: "https://github.com/orgs/acme/sso?authorization_request=1")!
        #expect(JobLogView.problem(GitHubError.ssoRequired(sso)).1 == sso)
        #expect(JobLogView.problem(GitHubError.http(status: 404, message: "The log couldn't be downloaded.")).0 == "GitHub has no log for this job.")
        #expect(JobLogView.problem(GitHubError.unauthorized).1 == nil)
    }
}
