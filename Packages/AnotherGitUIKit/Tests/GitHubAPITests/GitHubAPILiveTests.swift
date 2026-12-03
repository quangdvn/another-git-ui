import Foundation
import GHAuth
import Shell
import Synchronization
import Testing
@testable import GitHubAPI

/// Opt-in, read-only: `AGUI_LIVE=1 swift test --package-path Packages/AnotherGitUIKit --filter GitHubAPILiveTests`.
/// Prints logins, statuses and rate-limit numbers only, never tokens.
/// Serialized: the tests share one account's REST quota, which the ETag test measures.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["AGUI_LIVE"] == "1"))
struct GitHubAPILiveTests {
    @Test func everyAccountReachesGitHubAndPollsWithETags() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let cli = GhCLI(path: gh.path, runner: runner)
        let tokens = TokenProvider(cli: cli)
        let accounts = try await cli.accounts().filter { $0.status == .ok }
        #expect(!accounts.isEmpty)

        for account in accounts {
            let host = try #require(GitHubHost(account.host))
            let github = GitHubClient(host: host, transport: URLSessionTransport()) { rejected in
                if let rejected {
                    await tokens.invalidate(account.id, rejected: rejected)
                }
                return try await tokens.token(for: account.id)
            }
            struct User: Decodable { var login: String }
            let user = try JSONDecoder().decode(User.self, from: try await github.get("/user").body)
            #expect(user.login == account.login)

            let first = try await github.get("/notifications")
            let before = await github.rateLimits["core"]?.remaining
            let second = try await github.get("/notifications")
            let after = await github.rateLimits["core"]?.remaining
            print("live: \(account.id) user=\(user.login) notifications first=\(first.status) second=\(second.status) notModified=\(second.isNotModified) remaining \(before ?? -1)→\(after ?? -1) poll=\(second.pollInterval ?? -1)s")
            #expect(second.isNotModified)
            // A 304 must not spend quota. Other tools sharing the account can move the number, so allow it to rise.
            #expect((after ?? 0) >= (before ?? 0))
        }
    }

    /// Counts `gh auth token` runs, passing every command on to the real runner.
    final class CountingRunner: CommandRunner {
        let base: any CommandRunner
        private let reads = Mutex(0)
        var tokenReads: Int { reads.withLock { $0 } }

        init(_ base: any CommandRunner) {
            self.base = base
        }

        func run(_ command: Command) async throws -> CommandOutput {
            if command.arguments.starts(with: ["auth", "token"]) {
                reads.withLock { $0 += 1 }
            }
            return try await base.run(command)
        }

        func records(_ command: Command, separator: UInt8) -> AsyncThrowingStream<Data, any Error> {
            base.records(command, separator: separator)
        }
    }

    /// M6 step 1, live: once its lifetime is over, the token is read from gh again, and both work.
    @Test func aTokenIsReadAgainAfterItsLifetime() async throws {
        let runner = CountingRunner(SubprocessRunner())
        let gh = try #require(await GhLocator(runner: runner).locate())
        let tokens = TokenProvider(cli: GhCLI(path: gh.path, runner: runner), lifetime: .seconds(1))
        let account = AccountID(host: "github.com", login: "quangdvn")
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { rejected in
            if let rejected {
                await tokens.invalidate(account, rejected: rejected)
            }
            return try await tokens.token(for: account)
        }
        struct User: Decodable { var login: String }
        let first = try JSONDecoder().decode(User.self, from: try await github.get("/user").body)
        try await Task.sleep(for: .milliseconds(1_500))
        let second = try JSONDecoder().decode(User.self, from: try await github.get("/user").body)
        print("live: token reads=\(runner.tokenReads) users=\(first.login),\(second.login)")
        #expect(first.login == "quangdvn" && second.login == "quangdvn")
        #expect(runner.tokenReads == 2)
    }

    /// github.com has every feature `HostFeatures` reads by schema (checked 2026-12-03). Agent tasks depend on the
    /// account's Copilot plan, so they're printed, not expected.
    @Test func hostFeaturesOfGitHubCom() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let cli = GhCLI(path: gh.path, runner: runner)
        let tokens = TokenProvider(cli: cli)
        let accounts = try await cli.accounts().filter { $0.status == .ok && $0.host == "github.com" }
        #expect(!accounts.isEmpty)
        for (index, account) in accounts.enumerated() {
            let github = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in
                try await tokens.token(for: account.id)
            }
            let started = ContinuousClock.now
            let features = try await github.hostFeatures()
            print("live: account \(index + 1) host features stacks=\(features.stacks) mergeQueue=\(features.mergeQueue) agentMerge=\(features.agentMerge) agentTasks=\(features.agentTasks) in \(ContinuousClock.now - started)")
            #expect(features.stacks && features.mergeQueue && features.agentMerge)
        }
    }

    @Test func detailOfAPublicPullRequest() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let cli = GhCLI(path: gh.path, runner: runner)
        let tokens = TokenProvider(cli: cli)
        let account = try #require(try await cli.accounts().first { $0.status == .ok && $0.host == "github.com" })
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in
            try await tokens.token(for: account.id)
        }
        let started = ContinuousClock.now
        let detail = try await github.pullRequest(repository: "cli/cli", number: 15178)
        print("live: cli/cli#15178 state=\(detail.state) files=\(detail.fileCount) threads=\(detail.threadCount) checks=\(detail.checks.count) reviews=\(detail.latestReviews.count) body=\(detail.bodyHTML.count) chars in \(ContinuousClock.now - started)")
        #expect(detail.number == 15178)
        #expect(detail.state == .merged)
        #expect(!detail.checks.isEmpty)
        // The account can read cli/cli but not merge there.
        #expect(detail.viewerPermission == "READ" && !detail.viewerCanMerge)
    }

    @Test func filesOfAPublicPullRequestAcrossPages() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let cli = GhCLI(path: gh.path, runner: runner)
        let tokens = TokenProvider(cli: cli)
        let account = try #require(try await cli.accounts().first { $0.status == .ok && $0.host == "github.com" })
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in
            try await tokens.token(for: account.id)
        }
        let files = try await github.pullRequestFiles(repository: "cli/cli", number: 15178, perPage: 2)
        let lines = files.reduce(0) { $0 + ($1.hunks?.reduce(0) { $0 + $1.lines.count } ?? 0) }
        print("live: cli/cli#15178 files=\(files.count) withPatch=\(files.filter { $0.hunks != nil }.count) diffLines=\(lines)")
        #expect(files.count == 4)
        #expect(lines > 0)
    }

    /// M2 "done when": a PR with more than 300 files opens through the paginated files list.
    @Test func pullRequestWithMoreThan300FilesOpens() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let cli = GhCLI(path: gh.path, runner: runner)
        let tokens = TokenProvider(cli: cli)
        let account = try #require(try await cli.accounts().first { $0.status == .ok && $0.host == "github.com" })
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in
            try await tokens.token(for: account.id)
        }
        let started = ContinuousClock.now
        let detail = try await github.pullRequest(repository: "rust-lang/rust", number: 166833)
        let files = try await github.pullRequestFiles(repository: "rust-lang/rust", number: 166833)
        let marksStarted = ContinuousClock.now
        let more = try await github.remainingFiles(repository: "rust-lang/rust", number: 166833, after: try #require(detail.nextFilesCursor))
        print("live: rust-lang/rust#166833 files=\(files.count) of \(detail.fileCount) withPatch=\(files.filter { $0.hunks != nil }.count) in \(marksStarted - started); viewed marks \(detail.files.count)+\(more.count) in \(ContinuousClock.now - marksStarted)")
        #expect(files.count > 300)
        #expect(files.count == detail.fileCount)
        // Viewed marks come from GraphQL, 100 files a page.
        #expect(detail.files.count + more.count == detail.fileCount)
    }

    /// Two of this repository's merged commits (SHA-256 IDs, which `object(oid:)` takes as they are).
    @Test func pullRequestsBehindCommitsOfThisRepository() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let cli = GhCLI(path: gh.path, runner: runner)
        let tokens = TokenProvider(cli: cli)
        let account = try #require(try await cli.accounts().first { $0.status == .ok && $0.host == "github.com" })
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in
            try await tokens.token(for: account.id)
        }
        let commits = [
            "9577561692b692a3d81af87bb9c11f9ffefb9b1bd1f35ccd8dc9b57b84fb2b51",
            "b8e22057bb9912e02a475b65647bf5cd6a2c7e8d076f6ae1f9e81f38b8a82cb2",
        ]

        let found = try await github.pullRequests(forCommits: commits, owner: "quangdvn", name: "another-git-ui")

        print("live: commit pull requests \(commits.map { "\($0.prefix(7))→#\(found[$0]?.number ?? 0)" })")
        #expect(found[commits[0]]?.number == 17)
        #expect(found[commits[1]]?.number == 16)
        #expect(found[commits[0]]?.state == "MERGED")
    }

    /// M7 step 5: this repository's references, in one query: a merged pull request, a closed draft, and a number
    /// nothing has, which GitHub answers with null beside a `NOT_FOUND` error.
    @Test func referencesOfThisRepository() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let cli = GhCLI(path: gh.path, runner: runner)
        let tokens = TokenProvider(cli: cli)
        let account = try #require(try await cli.accounts().first { $0.status == .ok && $0.host == "github.com" })
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in
            try await tokens.token(for: account.id)
        }

        let found = try await github.references([106, 103, 999_999], owner: "quangdvn", name: "another-git-ui")

        print("live: references \(found.keys.sorted().map { "#\($0) \(found[$0].map { "\($0.kind) \($0.state)" } ?? "")" })")
        #expect(found[106]?.kind == .pullRequest && found[106]?.state == .merged)
        #expect(found[106]?.title.hasPrefix("feat: the graph opens at HEAD") == true)
        #expect(found[103]?.state == .closed)
        #expect(found[999_999] == nil)
    }

    /// This repository's README at a fixed commit on main: what a pull request without a local clone shows.
    @Test func historyAndBlameOfAFileWithoutAClone() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let cli = GhCLI(path: gh.path, runner: runner)
        let tokens = TokenProvider(cli: cli)
        let account = try #require(try await cli.accounts().first { $0.status == .ok && $0.host == "github.com" })
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in
            try await tokens.token(for: account.id)
        }
        let revision = "8cb5533a90cd1dd5065c48e19f4ad36963152344be683fe14e9e098f0897d0b8"

        let history = try await github.fileHistory(owner: "quangdvn", name: "another-git-ui", revision: revision, path: "README.md")
        let blame = try await github.blame(owner: "quangdvn", name: "another-git-ui", revision: revision, path: "README.md")

        let lines = blame.text?.split(separator: "\n", omittingEmptySubsequences: false).count ?? 0
        let covered = blame.ranges.reduce(0) { $0 + $1.lines.count }
        print("live: README history=\(history.count) [\(history.compactMap { $0.pullRequest.map { "#\($0.number)" } }.joined(separator: ","))] blame ranges=\(blame.ranges.count) lines=\(covered) ages=\(Set(blame.ranges.map(\.age)).sorted())")
        #expect(history.count >= 2)
        #expect(history.contains { $0.pullRequest?.number == 14 })
        #expect(blame.text != nil)
        // The ranges cover every line; the text ends with a newline, which leaves one empty piece.
        #expect(covered == lines - 1)
        #expect(blame.ranges.allSatisfy { (1...10).contains($0.age) })
    }

    /// BF-19, on this repository's CI while a pull request builds: a running job reads with its steps, and its log
    /// download is a 404 until it finishes. Skipped (printed) when nothing is running.
    @Test func aRunningJobHasStepsButNoLogYet() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let tokens = TokenProvider(cli: GhCLI(path: gh.path, runner: runner))
        let account = AccountID(host: "github.com", login: "quangdvn")
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in try await tokens.token(for: account) }
        struct Runs: Decodable { struct Run: Decodable { var id: Int }; var workflow_runs: [Run] }
        struct Jobs: Decodable { struct Job: Decodable { var id: Int; var status: String }; var jobs: [Jobs.Job] }
        let runs = try JSONDecoder().decode(Runs.self, from: try await github.get("/repos/quangdvn/another-git-ui/actions/runs", query: [URLQueryItem(name: "status", value: "in_progress")]).body)
        guard let run = runs.workflow_runs.first else {
            print("live: no run in progress on quangdvn/another-git-ui; skipped")
            return
        }
        let jobs = try JSONDecoder().decode(Jobs.self, from: try await github.get("/repos/quangdvn/another-git-ui/actions/runs/\(run.id)/jobs").body)
        let id = try #require(jobs.jobs.first { $0.status == "in_progress" }?.id)
        let job = try await github.job(repository: "quangdvn/another-git-ui", id: id)
        print("live: job \(job.name) \(job.status) steps=\(job.steps.map { "\($0.number):\($0.status.rawValue)" }.joined(separator: " "))")
        #expect(!job.isFinished)
        #expect(!job.steps.isEmpty)
        await #expect(throws: GitHubError.self) { try await github.jobLog(repository: "quangdvn/another-git-ui", jobID: id) }
    }

    @Test func actionsJobLogOfAPublicPullRequest() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let cli = GhCLI(path: gh.path, runner: runner)
        let tokens = TokenProvider(cli: cli)
        let account = try #require(try await cli.accounts().first { $0.status == .ok && $0.host == "github.com" })
        let github = GitHubClient(host: GitHubHost("github.com")!, transport: URLSessionTransport()) { _ in
            try await tokens.token(for: account.id)
        }
        let detail = try await github.pullRequest(repository: "cli/cli", number: 15178)
        let check = try #require(detail.checks.first { $0.jobID != nil && $0.outcome == .success })
        let log = try await github.jobLog(repository: "cli/cli", jobID: try #require(check.jobID))
        print("live: job log for '\(check.name)' lines=\(log.split(separator: "\n").count) bytes=\(log.utf8.count)")
        #expect(log.utf8.count > 100)
    }

    @Test func inboxCountsAndCost() async throws {
        let runner = SubprocessRunner()
        let gh = try #require(await GhLocator(runner: runner).locate())
        let cli = GhCLI(path: gh.path, runner: runner)
        let tokens = TokenProvider(cli: cli)
        for account in try await cli.accounts() where account.status == .ok {
            let github = GitHubClient(host: try #require(GitHubHost(account.host)), transport: URLSessionTransport()) { _ in
                try await tokens.token(for: account.id)
            }
            let started = ContinuousClock.now
            let result = try await github.inbox()
            let cold = ContinuousClock.now - started
            let warmStart = ContinuousClock.now
            _ = try await github.inbox()
            let warm = ContinuousClock.now - warmStart
            let counts = InboxSection.allCases.map { "\($0.rawValue)=\(result.inbox[$0].totalCount)" }.joined(separator: " ")
            print("live: \(account.id) inbox \(counts) cost=\(result.cost) remaining=\(result.remaining) partialSSO=\(result.ssoPartialOrganizations.count) errors=\(result.errors.count) cold=\(cold) warm=\(warm)")
            #expect(result.cost <= 5)
        }
    }
}
