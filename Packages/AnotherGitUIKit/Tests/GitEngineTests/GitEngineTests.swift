import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct GitEngineTests {
    let git = Git(runner: SubprocessRunner())

    @Test func inspectsAWorktreeFromASubfolder() async throws {
        let repo = try Fixture()
        try repo.commit("one", file: "Sources/one.txt", date: 1_700_000_000)
        try repo.git("remote", "add", "origin", "https://github.com/octo/hello.git")
        try repo.git("remote", "add", "my.fork", "https://user:secret@GHE.example.com/me/hello/")

        let info = try await git.inspect(repo.root.appending(path: "Sources"))

        #expect(info.repository == Repository(path: repo.realPath))
        #expect(info.head == .branch("main"))
        #expect(info.objectFormat == "sha1")
        #expect(info.gitHub == GitHubRepository(host: "github.com", owner: "octo", name: "hello"))
        #expect(info.remotes.first { $0.name == "my.fork" }?.gitHub == GitHubRepository(host: "ghe.example.com", owner: "me", name: "hello"))
    }

    @Test func pagesHistoryInTopologicalOrderWithItsRefs() async throws {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        try repo.git("tag", "v1")
        try repo.git("switch", "-q", "-c", "feature")
        try repo.commit("feature work", date: 1_700_000_100)
        try repo.git("switch", "-q", "main")
        try repo.commit("two", date: 1_700_000_200)
        try repo.git("merge", "-q", "--no-ff", "-m", "merge feature", "feature", date: 1_700_000_300)
        try repo.git("update-ref", "refs/remotes/origin/main", "HEAD")
        try repo.git("update-ref", "refs/remotes/origin/HEAD", "HEAD")
        let info = try await git.inspect(repo.root)

        let history = try await git.log(info)

        #expect(history.count == 4)
        let position = Dictionary(uniqueKeysWithValues: history.enumerated().map { ($1.id, $0) })
        for commit in history {
            #expect(commit.parents.allSatisfy { (position[$0] ?? -1) > position[commit.id]! }, "\(commit.subject) comes before its parents")
        }
        let merge = try #require(history.first)
        #expect(merge.subject == "merge feature")
        #expect(merge.parents.count == 2)
        #expect(merge.refs == [Ref(kind: .branch, name: "main", isHead: true), Ref(kind: .remoteBranch, name: "origin/main")])
        #expect(merge.authorName == "Ada")
        #expect(merge.authorDate == Date(timeIntervalSince1970: 1_700_000_300))
        #expect(history.first { $0.subject == "feature work" }?.refs == [Ref(kind: .branch, name: "feature")])
        #expect(history.last?.refs == [Ref(kind: .tag, name: "v1")])

        let page = try await git.log(info, skip: 1, limit: 2)
        #expect(page.map(\.id) == history[1...2].map(\.id))
    }

    @Test func readsSHA256Repositories() async throws {
        let repo = try Fixture(objectFormat: "sha256")
        try repo.commit("one", date: 1_700_000_000)

        let info = try await git.inspect(repo.root)
        let history = try await git.log(info)

        #expect(info.objectFormat == "sha256")
        #expect(history.first?.id.count == 64)
    }

    @Test func anEmptyRepositoryHasAnUnbornBranchAndNoHistory() async throws {
        let fixture = try Fixture()
        let info = try await git.inspect(fixture.root)

        #expect(info.head == .unborn("main"))
        #expect(try await git.log(info).isEmpty)
    }

    @Test func aDetachedHeadIsWalkedAndMarked() async throws {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        try repo.git("switch", "-q", "--detach")
        try repo.commit("only on HEAD", date: 1_700_000_100)

        let info = try await git.inspect(repo.root)
        let history = try await git.log(info)

        #expect(info.head == .detached(try repo.git("rev-parse", "HEAD")))
        #expect(history.first?.subject == "only on HEAD")
        #expect(history.first?.refs == [Ref(kind: .head, name: "HEAD", isHead: true)])
    }

    @Test func opensABareRepositoryWithGitDir() async throws {
        let repo = try Fixture()
        try repo.commit("one", date: 1_700_000_000)
        let bare = repo.root.deletingLastPathComponent().appending(path: "hello.git")
        try repo.git("clone", "-q", "--bare", repo.root.path, bare.path)

        let info = try await git.inspect(bare)

        #expect(info.repository.isBare)
        #expect(info.repository.name == "hello")
        #expect(try await git.log(info).map(\.subject) == ["one"])
    }

    @Test func handlesPathsWithSpacesAndUnicode() async throws {
        let repo = try Fixture("Dự án của tôi")
        try repo.commit("ghi chú", file: "tài liệu/ghi chú.txt", date: 1_700_000_000)

        let info = try await git.inspect(repo.root)

        #expect(info.repository.name == "Dự án của tôi")
        #expect(try await git.log(info).map(\.subject) == ["ghi chú"])
    }

    @Test func aFolderOutsideAnyRepositoryIsRejected() async throws {
        let folder = try Fixture(initialize: false).root

        await #expect(throws: GitError.notARepository(path: folder.standardizedFileURL.path)) {
            try await git.inspect(folder)
        }
    }

    @Test(arguments: [
        ("git@github.com:octo/hello.git", "github.com", "octo/hello", true),
        ("ssh://git@ssh.github.com:443/octo/hello.git", "ssh.github.com", "octo/hello", true),
        ("https://github.com/octo/hello", "github.com", "octo/hello", false),
        ("https://user:token@GHE.example.com/team/tool.git/", "ghe.example.com", "team/tool", false),
        ("git://github.com/octo/hello.git", "github.com", "octo/hello", false),
    ])
    func parsesRemoteURLs(url: String, host: String, fullName: String, isSSH: Bool) throws {
        let parsed = try #require(GitHubRepository.parse(url))
        #expect(parsed.repository.host == host)
        #expect(parsed.repository.fullName == fullName)
        #expect(parsed.isSSH == isSSH)
    }

    /// CR-03: an `https://login@host` remote names its account; a token or password in that place is never kept.
    @Test func httpsRemotesKeepOnlyALoginLikeUser() throws {
        #expect(GitHubRepository.parseRemote("https://octo-cat@github.com/octo/hello.git")?.httpsUser == "octo-cat")
        #expect(GitHubRepository.parseRemote("https://octo_acme@github.com/acme/tool")?.httpsUser == "octo_acme")
        for url in ["https://user:secret@github.com/octo/hello", "https://ghp_FAKE@github.com/octo/hello",
                    "https://github_pat_FAKE@github.com/octo/hello", "https://github.com/octo/hello", "git@github.com:octo/hello.git"] {
            #expect(GitHubRepository.parseRemote(url)?.httpsUser == nil)
        }
    }

    @Test(arguments: ["/Users/me/repos/hello.git", "../hello", "file:///tmp/hello.git"])
    func localRemotesHaveNoGitHubRepository(url: String) {
        #expect(GitHubRepository.parse(url) == nil)
    }

    /// CR-13: GitHub's compare page keeps a branch's slashes and escapes what a URL path can't hold.
    @Test(arguments: [
        ("feat/graph", "https://github.com/octo/hello/compare/main...feat/graph?expand=1"),
        ("fix#42", "https://github.com/octo/hello/compare/main...fix%2342?expand=1"),
        ("50%-off", "https://github.com/octo/hello/compare/main...50%25-off?expand=1"),
        ("đặng/ý-tưởng", "https://github.com/octo/hello/compare/main...%C4%91%E1%BA%B7ng/%C3%BD-t%C6%B0%E1%BB%9Fng?expand=1"),
    ])
    func compareURLsEscapeBranchNames(branch: String, expected: String) {
        let repository = GitHubRepository(host: "github.com", owner: "octo", name: "hello")
        #expect(repository.compareURL(base: "main", head: branch)?.absoluteString == expected)
    }

    /// BF-13: a command line the app offers to copy gives each argument back whole when a shell runs it.
    @Test func commandLinesSurviveAShell() throws {
        let arguments = ["-C", "/Users/me/Library/Application Support/AnotherGitUI/Worktrees/octo-app/pr-7", "it's", "$HOME", "a\"b", "--git-dir=/x y", "plain/path", ""]
        let line = Git.commandLine(arguments)
        #expect(line.hasPrefix("git -C '/Users/me/Library/Application Support/"))
        #expect(Git.commandLine(["fetch", "--no-tags", "origin", "pull/7/head"]) == "git fetch --no-tags origin pull/7/head")

        // The shell's printf stands in for git: it prints each argument it got on its own line.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "printf '%s\\n' " + line.dropFirst("git ".count)]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(printed.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init) == arguments)
    }

    @Test func sshAliasesMapToTheirRealHost() async throws {
        // As `ssh -G` reports for an alias that uses GitHub's SSH endpoint on port 443.
        let runner = FakeCommandRunner { command in
            if command.executable == "/usr/bin/ssh" {
                return command.arguments == ["-G", "personal-github"]
                    ? .exited(0, stdout: "user git\nhostname ssh.github.com\nport 443\nidentityfile ~/.ssh/id_ed25519_personal\nidentityfile ~/.ssh/id_rsa\n")
                    : .exited(255)
            }
            return .exited(0, stdout: "remote.origin.url\ngit@personal-github:octo/hello.git\0remote.odd.url\ngit@-oLogFile:octo/odd.git\0")
        }

        let remotes = try await Git(runner: runner).remotes(Repository(path: "/repo"))

        #expect(remotes == [
            Remote(name: "origin", gitHub: GitHubRepository(host: "github.com", owner: "octo", name: "hello"),
                   identityFiles: ["~/.ssh/id_ed25519_personal", "~/.ssh/id_rsa"]),
            Remote(name: "odd", gitHub: GitHubRepository(host: "-ologfile", owner: "octo", name: "odd")),
        ])
        // A host that looks like an option never reaches ssh.
        #expect(runner.commands.filter { $0.executable == "/usr/bin/ssh" }.map(\.arguments) == [["-G", "personal-github"]])
    }

    /// Opt-in: `AGUI_GIT_PERF_REPO=<clone of git/git>`. With a commit-graph (`git commit-graph write --reachable`)
    /// the first page must show within 150 ms; without one, git's topological walk alone takes ~0.8 s.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] != nil))
    func firstPageOfALargeHistoryIsFast() async throws {
        let path = ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] ?? ""
        let info = try await git.inspect(URL(fileURLWithPath: path))
        let hasGraph = FileManager.default.fileExists(atPath: "\(path)/.git/objects/info/commit-graph")
        // The median of three, since a busy machine can slow a single run.
        var times: [Duration] = []
        var page: [Commit] = []
        for _ in 0..<3 {
            let started = ContinuousClock.now
            page = try await git.log(info)
            times.append(ContinuousClock.now - started)
        }
        let elapsed = times.sorted()[1]
        print("perf: first page commits=\(page.count) commitGraph=\(hasGraph) median \(elapsed) of \(times)")
        #expect(page.count == Git.pageSize)
        if hasGraph {
            #expect(elapsed < .milliseconds(150))
        }
    }
}

/// BF-20: an author's newest commit on a remote's branches, matched by the whole email in any case.
@Suite struct NewestCommitByEmailTests {
    @Test func findsTheAuthorsNewestCommitOnTheRemote() async throws {
        let repo = try Fixture()
        // origin/main has "pushed"; origin/other has "other" on top of it; "local" is only on main.
        try repo.git("commit", "-q", "--allow-empty", "-m", "pushed", "--author=Octo <123+Octo@users.noreply.github.com>")
        try repo.git("update-ref", "refs/remotes/origin/main", "HEAD")
        try repo.git("switch", "-q", "-c", "side")
        try repo.git("commit", "-q", "--allow-empty", "-m", "other", "--author=Cat <1234+octo@users.noreply.github.com>", date: 1_700_000_200)
        try repo.git("update-ref", "refs/remotes/origin/other", "HEAD")
        try repo.git("switch", "-q", "main")
        try repo.git("commit", "-q", "--allow-empty", "-m", "local", "--author=Octo <123+Octo@users.noreply.github.com>", date: 1_700_000_300)
        let git = Git(runner: SubprocessRunner())
        let repository = try await git.inspect(repo.root).repository
        let pushed = try repo.git("rev-parse", "origin/main")

        #expect(try await git.newestCommit(byEmail: "123+octo@users.noreply.github.com", onRemote: "origin", in: repository) == pushed)
        #expect(try await git.newestCommit(byEmail: "1234+octo@users.noreply.github.com", onRemote: "origin", in: repository) == (try repo.git("rev-parse", "origin/other")))
        #expect(try await git.newestCommit(byEmail: "nobody@example.com", onRemote: "origin", in: repository) == nil)
        #expect(try await git.newestCommit(byEmail: "123+octo@users.noreply.github.com", onRemote: "upstream", in: repository) == nil)
    }
}
