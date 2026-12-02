import Foundation
import Shell
import Synchronization
import Testing
@testable import GHAuth

@Suite struct TokenProviderTests {
    let account = AccountID(host: "github.com", login: "octo-one")

    @Test func readsEachTokenOnceUntilInvalidated() async throws {
        let issued = Mutex(0)
        let runner = FakeCommandRunner { command in
            #expect(command.arguments == ["auth", "token", "-h", "github.com", "-u", "octo-one"])
            try await Task.sleep(for: .milliseconds(50))
            let number = issued.withLock { $0 += 1; return $0 }
            return .exited(0, stdout: "gho_TEST\(number)\n")
        }
        let provider = TokenProvider(cli: GhCLI(path: "/opt/homebrew/bin/gh", runner: runner))

        async let first = provider.token(for: account)
        async let second = provider.token(for: account)
        #expect(try await [first, second] == ["gho_TEST1", "gho_TEST1"])
        #expect(try await provider.token(for: account) == "gho_TEST1")
        #expect(runner.commands.count == 1)

        await provider.invalidate(account)
        #expect(try await provider.token(for: account) == "gho_TEST2")
        #expect(runner.commands.count == 2)
    }
}

@Suite struct GhConfigWatcherTests {
    @Test func findsTheConfigDirectoryLikeGhDoes() {
        #expect(GhConfigWatcher.directory(environment: ["GH_CONFIG_DIR": "/tmp/a", "XDG_CONFIG_HOME": "/tmp/x"], home: "/Users/me") == "/tmp/a")
        #expect(GhConfigWatcher.directory(environment: ["XDG_CONFIG_HOME": "/tmp/x"], home: "/Users/me") == "/tmp/x/gh")
        #expect(GhConfigWatcher.directory(environment: [:], home: "/Users/me") == "/Users/me/.config/gh")
    }

    @Test func aBurstOfChangesYieldsOneSignal() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "gh-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let changes = GhConfigWatcher.changes(in: directory.path, debounce: .milliseconds(200))
        let counter = Task {
            var count = 0
            for await _ in changes { count += 1 }
            return count
        }
        for version in 0..<5 {
            // Like gh: write a new hosts.yml and swap it in.
            try Data("version: \(version)\n".utf8).write(to: directory.appending(path: "hosts.yml"), options: .atomic)
        }
        try await Task.sleep(for: .milliseconds(800))
        counter.cancel()
        #expect(await counter.value == 1)
    }

    /// gh 2.106 rewrites hosts.yml in place, which leaves the directory unchanged (BF-06). A replaced file is followed.
    @Test func rewritingHostsInPlaceYieldsAlsoAfterAReplace() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "gh-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let hosts = directory.appending(path: "hosts.yml")
        try Data("version: 0\n".utf8).write(to: hosts)

        let count = Mutex(0)
        let changes = GhConfigWatcher.changes(in: directory.path, debounce: .milliseconds(100))
        let counter = Task {
            for await _ in changes { count.withLock { $0 += 1 } }
        }
        defer { counter.cancel() }
        func rewriteInPlace(_ text: String) throws {
            let handle = try FileHandle(forWritingTo: hosts)
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
        }

        try rewriteInPlace("version: 1\n")
        try await Task.sleep(for: .milliseconds(500))
        #expect(count.withLock { $0 } == 1)
        try Data("version: 2\n".utf8).write(to: hosts, options: .atomic)
        try await Task.sleep(for: .milliseconds(500))
        try rewriteInPlace("version: 3\n")
        try await Task.sleep(for: .milliseconds(500))
        #expect(count.withLock { $0 } == 3)
    }
}
