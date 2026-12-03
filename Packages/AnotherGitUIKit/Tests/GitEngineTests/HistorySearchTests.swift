import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct HistorySearchTests {
    let git = Git(runner: SubprocessRunner())

    @Test(arguments: [
        ("fix crash", HistoryQuery(words: ["fix", "crash"])),
        (#"message:"fix the crash" author:ada"#, HistoryQuery(words: ["fix the crash"], authors: ["ada"])),
        (#"file:src/a.swift FILE:"docs/My File.md""#, HistoryQuery(files: ["src/a.swift", "docs/My File.md"])),
        (#"after:2024-01-01 before:"2 weeks ago""#, HistoryQuery(after: "2024-01-01", before: "2 weeks ago")),
        ("change:merge_commit_sha", HistoryQuery(change: .text("merge_commit_sha"))),
        ("change:/merge_[a-z]+/", HistoryQuery(change: .pattern("merge_[a-z]+"))),
        ("change:/", HistoryQuery(change: .text("/"))),
        (#""author:x" foo:bar"#, HistoryQuery(words: ["author:x", "foo:bar"])),
        ("author: file:  ", HistoryQuery()),
        ("  bloom  author:peff  ", HistoryQuery(words: ["bloom"], authors: ["peff"])),
    ])
    func parsesQueries(text: String, query: HistoryQuery) {
        #expect(HistoryQuery(parsing: text) == query)
        // Written out again, it reads back the same.
        #expect(HistoryQuery(parsing: query.text) == query)
    }

    @Test func buildsGitFlags() {
        let query = HistoryQuery(words: ["fix", "bug"], authors: ["ada"], files: ["a b.txt", "/docs/*.md"], after: "2024-01-01", before: "2024-02-01",
                                 change: .pattern("x[0-9]"))
        let arguments = Git.searchArguments(query, window: SearchWindow(since: 100), walk: ["--branches", "--remotes", "--"], limit: 50)
        #expect(arguments == [
            "log", "-z", "--decorate=full", "--format=\(Git.commitFormat)", "-i", "--fixed-strings", "--all-match", "--grep=fix", "--grep=bug",
            "--use-mailmap", "--author=ada", "--since=2024-01-01", "--until=2024-02-01", "-Gx[0-9]", "--no-textconv",
            "--since-as-filter=@100", "-n", "50", "--branches", "--remotes", "--", ":(literal)a b.txt", ":(glob)docs/*.md",
        ])
        // A window's end and `before:` are one bound in git, so the earlier of the two goes in, once.
        let ended = Git.searchArguments(query, window: SearchWindow(since: 100, until: 199), walk: ["--"], limit: 50, before: 150)
        #expect(ended.filter { $0.hasPrefix("--until") || $0.hasPrefix("--min-age") } == ["--min-age=150"])
        #expect(Git.searchArguments(query, window: SearchWindow(until: 199), walk: ["--"], limit: 50, before: 500).contains("--min-age=199"))
        // A content search alone has no message flags.
        #expect(Git.searchArguments(HistoryQuery(change: .text("x")), window: SearchWindow(), walk: ["--"], limit: 1)
            == ["log", "-z", "--decorate=full", "--format=\(Git.commitFormat)", "-i", "-Sx", "--no-textconv", "-n", "1", "--"])
    }

    /// Every date falls in exactly one window, newest window first, newer windows holding fewer commits; a short history
    /// stays whole.
    @Test func splitsDatesIntoWindows() {
        #expect(Git.windows((0..<1_999).map(Int64.init), parts: 8) == [SearchWindow()])
        let dates = (0..<4_000).map { Int64($0 / 2) }
        let windows = Git.windows(dates, parts: 4)
        #expect(windows == [
            SearchWindow(since: 1_645, until: nil), SearchWindow(since: 1_236, until: 1_644),
            SearchWindow(since: 732, until: 1_235), SearchWindow(since: nil, until: 731),
        ])
        // Many commits in one second: no empty windows, and still every date once.
        let crowded = Array(repeating: Int64(7), count: 3_000) + (0..<1_000).map { Int64(100 + $0) }
        let parts = Git.windows(crowded.sorted(), parts: 8)
        for date in crowded {
            #expect(parts.count { ($0.since ?? .min) <= date && date <= ($0.until ?? .max) } == 1)
        }
        #expect(!parts.contains { ($0.since ?? .min) > ($0.until ?? .max) })
    }

    /// Ada's old address, mapped to her new one by `.mailmap`; Bob; files with a space and an accent; content added
    /// and removed.
    func repository() throws -> Fixture {
        let repo = try Fixture()
        try repo.write(Data("Ada <ada@example.com> <ada@old.example>\n".utf8), to: ".mailmap")
        try repo.write(Data("let needle = 1\n".utf8), to: "src/a b.swift")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "Add the needle", "--author=Ada Old <ada@old.example>", date: 1_700_000_000)
        try repo.write(Data("# Notes\n".utf8), to: "docs/é.md")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "Write the notes", "--author=Bob <bob@example.com>", date: 1_700_000_100)
        try repo.write(Data("let haystack = 2\n".utf8), to: "src/a b.swift")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "Remove the needle\n\nFixes the crash.", date: 1_700_000_200)
        try repo.write(Data("# Notes\nfix the crash\n".utf8), to: "docs/é.md")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "Describe the crash fix", "--author=Bob <bob@example.com>", date: 1_700_000_300)
        return repo
    }

    /// Each window's commits in its order, the windows in theirs, as the app shows them.
    func subjects(_ text: String, windows: [SearchWindow] = [SearchWindow()], limit: Int = Git.searchLimit, in repo: Fixture) async throws -> [String] {
        var found: [Int: [String]] = [:]
        for try await event in git.search(HistoryQuery(parsing: text), walk: ["--branches", "--remotes", "--"], windows: windows, limit: limit,
                                          in: Repository(path: repo.root.path)) {
            if case .found(let commit, let part) = event {
                found[part, default: []].append(commit.subject)
            }
        }
        return found.keys.sorted().flatMap { found[$0]! }
    }

    @Test func findsByEachQualifierAndTheirCombinations() async throws {
        let repo = try repository()
        #expect(try await subjects("NEEDLE", in: repo) == ["Remove the needle", "Add the needle"])
        // The body counts, and every word must match.
        #expect(try await subjects("crash fixes", in: repo) == ["Remove the needle"])
        #expect(try await subjects(#"message:"the crash""#, in: repo) == ["Describe the crash fix", "Remove the needle"])
        // `.mailmap` makes Ada's old address hers.
        #expect(try await subjects("author:ada@example.com", in: repo) == ["Remove the needle", "Add the needle"])
        #expect(try await subjects("author:bob author:nobody", in: repo) == ["Describe the crash fix", "Write the notes"])
        #expect(try await subjects(#"file:"src/a b.swift""#, in: repo) == ["Remove the needle", "Add the needle"])
        #expect(try await subjects("file:docs/é.md", in: repo) == ["Describe the crash fix", "Write the notes"])
        #expect(try await subjects("file:**/*.md", in: repo) == ["Describe the crash fix", "Write the notes"])
        #expect(try await subjects("file:docs/", in: repo) == ["Describe the crash fix", "Write the notes"])
        #expect(try await subjects("after:@1700000150 before:@1700000250", in: repo) == ["Remove the needle"])
        #expect(try await subjects("change:needle", in: repo) == ["Remove the needle", "Add the needle"])
        #expect(try await subjects("change:/hay[a-z]+/", in: repo) == ["Remove the needle"])
        #expect(try await subjects("change:needle author:bob", in: repo) == [])
        #expect(try await subjects("crash file:docs/é.md", in: repo) == ["Describe the crash fix"])
        #expect(try await subjects("needle", limit: 1, in: repo) == ["Remove the needle"])
    }

    /// Windows run at once and come back in their order, finding what one walk finds.
    @Test func windowsFindWhatOneWalkFinds() async throws {
        let repo = try repository()
        let windows = [SearchWindow(since: 1_700_000_150), SearchWindow(since: 1_700_000_050, until: 1_700_000_149), SearchWindow(until: 1_700_000_049)]
        #expect(try await subjects("the", windows: windows, in: repo) == (try await subjects("the", in: repo)))
        #expect(try await subjects("change:needle", windows: windows, in: repo) == ["Remove the needle", "Add the needle"])
    }

    /// A commit dated before its parent (a wrong clock) doesn't hide the parent from a newer window: `--max-age` would
    /// stop the walk there.
    @Test func aSkewedCommitDoesNotHideOlderHistory() async throws {
        let repo = try Fixture()
        try repo.commit("base", date: 1_700_000_000)
        try repo.write(Data("needle\n".utf8), to: "a.txt")
        try repo.git("add", "-A")
        try repo.git("commit", "-q", "-m", "Add the needle", date: 1_700_000_500)
        try repo.commit("skewed", date: 1_600_000_000)
        try repo.commit("tip", date: 1_700_000_600)
        let windows = [SearchWindow(since: 1_700_000_400), SearchWindow(until: 1_700_000_399)]
        #expect(try await subjects("change:needle", windows: windows, in: repo) == ["Add the needle"])
    }

    /// `before:` holds in a window with an end of its own: git keeps the last of `--until` and `--min-age` it's given,
    /// which let the middle window's newer match through.
    @Test func beforeHoldsInEveryWindow() async throws {
        let repo = try repository()
        let windows = [SearchWindow(since: 1_700_000_250), SearchWindow(since: 1_700_000_050, until: 1_700_000_249), SearchWindow(until: 1_700_000_049)]
        #expect(try await subjects("change:needle before:@1700000100", windows: windows, in: repo) == ["Add the needle"])
        #expect(try await subjects("the before:@1700000250", windows: windows, in: repo) == ["Remove the needle", "Write the notes", "Add the needle"])
    }

    /// One window fails while another still reads: the search ends with the failure, and the window it stopped isn't
    /// reported as finished, which would pass its part off as complete.
    @Test func aFailedWindowStopsTheOthersWithoutFinishingThem() async throws {
        let runner = FakeCommandRunner { command in
            if command.arguments.contains("--min-age=99") {
                return .exited(128, stderr: "fatal: unable to read tree")
            }
            try await Task.sleep(for: .seconds(30))
            return .exited(0)
        }
        var events: [SearchEvent] = []
        var failure: (any Error)?
        do {
            for try await event in Git(runner: runner).search(HistoryQuery(change: .text("x")), walk: ["--"], windows: [SearchWindow(since: 100), SearchWindow(until: 99)],
                                                               in: Repository(path: "/work/hello")) {
                events.append(event)
            }
        } catch {
            failure = error
        }
        #expect(failure as? GitError == .failed(command: "log", message: "fatal: unable to read tree"))
        #expect(events.isEmpty)
    }

    @Test func aBadPatternFailsWithGitsMessage() async throws {
        let repo = try repository()
        await #expect(throws: GitError.self) {
            _ = try await subjects("change:/[/", in: repo)
        }
    }

    /// Stopping early stops git, and reading the windows' bounds works on a fixture.
    @Test func stopsEarlyAndReadsBounds() async throws {
        let repo = try repository()
        for try await event in git.search(HistoryQuery(words: ["the"]), walk: ["--branches", "--remotes", "--"], in: Repository(path: repo.root.path)) {
            if case .found = event {
                break
            }
        }
        #expect(try await git.searchWindows(["--branches", "--remotes", "--"], parts: 8, in: Repository(path: repo.root.path)) == [SearchWindow()])
    }
}

/// Opt-in: `AGUI_GIT_PERF_REPO=<a git/git clone> swift test --filter HistorySearchPerformanceTests`. Each kind of search
/// finds its first commit within a second; a content search runs in eight windows of commit dates.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] != nil))
struct HistorySearchPerformanceTests {
    let git = Git(runner: SubprocessRunner())

    @Test(arguments: ["bloom", "author:peff bloom", "file:builtin/log.c", "after:2024-01-01 before:2024-02-01", "change:bloom_filter_settings",
                      "change:/bloom_filter_[a-z]+/", "change:bloom_filter_settings before:2021-06-01"])
    func theFirstCommitComesWithinASecond(text: String) async throws {
        let repository = Repository(path: ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] ?? "")
        let walk = ["--branches", "--remotes", "--"]
        let query = HistoryQuery(parsing: text)
        var windows = [SearchWindow()]
        if query.change != nil {
            let reading = ContinuousClock.now
            windows = try await git.searchWindows(walk, parts: 8, in: repository)
            print("SEARCH windows: \(windows.count) in \(ContinuousClock.now - reading)")
        }
        let started = ContinuousClock.now
        var first: Duration?
        var found = 0
        for try await event in git.search(query, walk: walk, windows: windows, in: repository) {
            if case .found = event {
                found += 1
                first = first ?? ContinuousClock.now - started
            }
        }
        print("SEARCH \(text): first after \(first.map { "\($0)" } ?? "none"), all in \(ContinuousClock.now - started), \(found) commits")
        #expect(first.map { $0 < .seconds(1) } == true)
    }
}
