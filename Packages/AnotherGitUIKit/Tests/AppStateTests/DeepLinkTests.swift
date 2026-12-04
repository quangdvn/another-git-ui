import Foundation
import GHAuth
import GitEngine
import GitHubAPI
import Shell
import Testing
@testable import AppState

@MainActor
@Suite struct DeepLinkTests {
    static let account = AccountID(host: "github.com", login: "octo-one")
    nonisolated static let summaryReply = #"""
    {"data":{"repository":{"pullRequest":{"id":"PR_9","number":9,"title":"Fix the graph","url":"https://github.com/octo-org/app/pull/9",
     "isDraft":false,"updatedAt":"2026-11-30T10:00:00Z","repository":{"nameWithOwner":"octo-org/app"},"author":{"login":"octo-two","avatarUrl":null},
     "reviewDecision":null,"statusCheckRollup":null,"additions":3,"deletions":1,"comments":{"totalCount":0}}}}}
    """#

    @Test func linksToPullRequestsAndRepositoriesAreRead() throws {
        #expect(DeepLink(url: try #require(URL(string: "another-git-ui://pr/octo-org/app/42"))) == .pullRequest(owner: "octo-org", name: "app", number: 42))
        #expect(DeepLink(url: try #require(URL(string: "another-git-ui:///pr/octo-org/my.repo_1/7"))) == .pullRequest(owner: "octo-org", name: "my.repo_1", number: 7))
        #expect(DeepLink(url: try #require(URL(string: "another-git-ui://repo?path=/Users/octo/src/app%20two"))) == .repository(path: "/Users/octo/src/app two"))
        #expect(DeepLink(url: try #require(URL(string: "another-git-ui://repo?path=~/src/app"))) == .repository(path: NSHomeDirectory() + "/src/app"))
    }

    @Test func otherLinksAreRejected() throws {
        for link in [
            "https://github.com/octo-org/app/pull/42", "another-git-ui://pr/octo-org/app", "another-git-ui://pr/octo-org/app/0",
            "another-git-ui://pr/octo-org/app/42/files", "another-git-ui://pr/octo%20org/app/42", "another-git-ui://repo",
            "another-git-ui://repo?path=src/app", "another-git-ui://settings",
        ] {
            #expect(DeepLink(url: try #require(URL(string: link))) == nil, "\(link)")
        }
    }

    /// M8: an editor's link puts the path last, so everything after `path=` is the path, `&` and `#` included; what
    /// `open` percent-encodes (spaces, non-ASCII characters) is decoded.
    @Test func editorLinksAreReadWithThePathLast() throws {
        let links: [(String, DeepLink)] = [
            ("another-git-ui://blame?line=12&path=/Users/octo/src/app/main.swift", .blame(path: "/Users/octo/src/app/main.swift", line: 12)),
            ("another-git-ui://history?line=3&path=/Users/octo/My%20Project/caf%C3%A9.swift", .history(path: "/Users/octo/My Project/café.swift", line: 3)),
            ("another-git-ui://blame?line=1&path=/tmp/a&b%20#1.txt", .blame(path: "/tmp/a&b #1.txt", line: 1)),
            ("another-git-ui://blame?line=2&path=/tmp/x&line=9.txt", .blame(path: "/tmp/x&line=9.txt", line: 2)),
            ("another-git-ui://history?path=/tmp/a.swift", .history(path: "/tmp/a.swift", line: nil)),
            ("another-git-ui:///blame?line=4&path=~/a.swift", .blame(path: NSHomeDirectory() + "/a.swift", line: 4)),
        ]
        for (text, link) in links {
            #expect(DeepLink(url: try #require(URL(string: text))) == link, "\(text)")
        }
        for link in [DeepLink.blame(path: "/Users/octo/My Project/café&#%?+.swift", line: 7), .history(path: "/tmp/a.swift", line: nil)] {
            #expect(DeepLink(url: link.url) == link)
        }
        for text in [
            "another-git-ui://blame?line=0&path=/tmp/a", "another-git-ui://blame?line=abc&path=/tmp/a", "another-git-ui://history?line=-1&path=/tmp/a",
            "another-git-ui://blame?line=3&path=src/a.swift", "another-git-ui://blame?line=3", "another-git-ui://blame?xpath=/tmp/a",
            "another-git-ui://blame/more?path=/tmp/a", "another-git-ui://blame?path=/",
        ] {
            #expect(DeepLink(url: try #require(URL(string: text))) == nil, "\(text)")
        }
    }

    /// One suite per test, emptied first, so test runs don't pile up files in ~/Library/Preferences.
    func makeModel(_ test: String, signedIn: Bool = true, repositories: [Repository] = [], inbox: Inbox? = nil,
                   reply: @escaping @Sendable (URLRequest) -> (Data, HTTPURLResponse)) async throws -> (AppModel, FakeCommandRunner, FakeHTTPTransport) {
        let suite = "io.github.quangdvn.AnotherGitUI.tests.DeepLink.\(test.prefix { $0 != "(" })"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        if signedIn {
            defaults.set(Self.account.storageKey, forKey: SettingsKey.selectedAccount)
        }
        defaults.set(try JSONEncoder().encode(repositories), forKey: SettingsKey.repositories)
        let files = MemoryFiles()
        if let inbox {
            try await files.write(InboxStore.encoder.encode(inbox), InboxStore.fileName, for: Self.account)
        }
        let runner = FakeCommandRunner { command in
            command.arguments.starts(with: ["auth", "token"]) ? .exited(0, stdout: "gho_TEST\n") : .exited(1)
        }
        let transport = FakeHTTPTransport { reply($0) }
        let model = AppModel(runner: runner, setupCheck: SetupCheck(locator: GhLocator(runner: runner), runner: runner), files: files,
                             notifier: CheckOutPlanTests.SilentNotifier(), defaults: defaults) { transport }
        return (model, runner, transport)
    }

    @Test func aPullRequestInTheInboxIsSelectedInItsSection() async throws {
        let assigned = CommandPaletteTests.pullRequest("PR_12", "Tidy", repository: "octo-org/app", number: 12)
        let inbox = Inbox(sections: [.assigned: .init(totalCount: 1, pullRequests: [assigned])], fetchedAt: Date(timeIntervalSince1970: 1_000))
        let (model, _, transport) = try await makeModel(#function, inbox: inbox) { HTTPURLResponse.reply(500, to: $0) }

        #expect(await model.open(.pullRequest(owner: "Octo-Org", name: "App", number: 12)) == .opened)

        #expect(model.navigation.sidebar == .inbox(.assigned))
        #expect(model.navigation.pullRequests[.assigned] == "PR_12")
        #expect(transport.requests.isEmpty)
    }

    @Test func aPullRequestOutsideTheInboxIsLookedUp() async throws {
        let (model, _, transport) = try await makeModel(#function) { HTTPURLResponse.reply(200, Self.summaryReply, to: $0) }

        #expect(await model.open(.pullRequest(owner: "octo-org", name: "app", number: 9)) == .opened)

        guard case .pullRequest(let summary) = model.navigation.sidebar else {
            Issue.record("expected the pull request page, got \(String(describing: model.navigation.sidebar))")
            return
        }
        #expect(summary.id == "PR_9")
        #expect(summary.author == "octo-two")
        #expect(transport.requests.count == 1)
        #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer gho_TEST")
    }

    @Test func aFailedLookupSaysWhyAndStaysPut() async throws {
        let (model, _, _) = try await makeModel(#function) {
            HTTPURLResponse.reply(200, #"{"data":{"repository":null},"errors":[{"type":"NOT_FOUND","message":"Could not resolve to a Repository with the name 'octo-org/gone'."}]}"#, to: $0)
        }
        let outcome = await model.open(.pullRequest(owner: "octo-org", name: "gone", number: 1))
        guard case .failed(let message) = outcome else {
            Issue.record("expected a failure, got \(outcome)")
            return
        }
        #expect(message.contains("octo-org/gone"))
        #expect(model.navigation.sidebar == .inbox(.reviewRequested))
    }

    @Test func withoutAnAccountThereIsNothingToLookUpWith() async throws {
        let (model, _, transport) = try await makeModel(#function, signedIn: false) { HTTPURLResponse.reply(500, to: $0) }
        #expect(await model.open(.pullRequest(owner: "octo-org", name: "app", number: 9)) == .failed("Sign in with gh first, then check again in Setup."))
        #expect(transport.requests.isEmpty)
    }

    @Test func aLinkedRepositoryOpensAndAnUnlinkedOneAsksBeforeGitRuns() async throws {
        let folder = FileManager.default.temporaryDirectory.path // /var/…, a symlink to /private/var/…
        let linked = Repository(path: Git.resolved(folder))
        let (model, runner, _) = try await makeModel(#function, repositories: [linked]) { HTTPURLResponse.reply(500, to: $0) }

        #expect(await model.open(.repository(path: folder)) == .opened)
        #expect(model.navigation.sidebar == .repository(linked))

        #expect(await model.open(.repository(path: "/tmp/agui-not-linked")) == .confirmRepository(path: "/tmp/agui-not-linked"))
        #expect(model.repositories.repositories == [linked])
        #expect(runner.commands.isEmpty)
    }

    /// M8: an editor's link opens the file's blame or history in its repository. The repository is the nearest folder
    /// with `.git`, found without git: a submodule's file is its own, and one that isn't added asks first.
    @Test func anEditorsLinkOpensTheFileInItsRepositoryOrAsksFirst() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "agui-links-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let files = FileManager.default
        for folder in ["app/.git", "app/Sources", "app/vendor/lib", "other/.git", "loose"] {
            try files.createDirectory(at: base.appending(path: folder), withIntermediateDirectories: true)
        }
        for file in ["app/Sources/main.swift", "app/vendor/lib/.git", "app/vendor/lib/x.c", "other/y.swift", "loose/z.swift"] {
            try Data().write(to: base.appending(path: file))
        }
        let root = Git.resolved(base.path)
        let linked = Repository(path: root + "/app")
        let (model, runner, _) = try await makeModel(#function, repositories: [linked]) { HTTPURLResponse.reply(500, to: $0) }
        let main = base.path + "/app/Sources/main.swift"

        #expect(await model.open(.blame(path: main, line: 12)) == .opened)
        #expect(model.navigation.sidebar == .repository(linked))
        #expect(model.repository(linked).paletteRequest?.target == .blame(path: "Sources/main.swift", line: 12))
        #expect(await model.open(.history(path: main, line: 4)) == .opened)
        #expect(model.repository(linked).paletteRequest?.target == .lineHistory(path: "Sources/main.swift", line: 4))
        #expect(await model.open(.history(path: main, line: nil)) == .opened)
        #expect(model.repository(linked).paletteRequest?.target == .file(path: "Sources/main.swift"))

        #expect(await model.open(.blame(path: base.path + "/app/vendor/lib/x.c", line: 1)) == .confirmRepository(path: root + "/app/vendor/lib"))
        #expect(await model.open(.blame(path: base.path + "/other/y.swift", line: 1)) == .confirmRepository(path: root + "/other"))
        #expect(await model.open(.history(path: base.path + "/loose/z.swift", line: 1)) == .failed("\(base.path)/loose/z.swift isn't in a git repository."))
        #expect(runner.commands.isEmpty)
    }
}
