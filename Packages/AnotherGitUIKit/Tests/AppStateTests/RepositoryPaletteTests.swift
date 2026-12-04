import Foundation
import GitEngine
import Shell
import Testing
@testable import AppState

/// ⌘K in a repository (M8): its views, branches and loaded commits at once, then its tags and files, and a commit
/// beyond the loaded history by its ID.
@MainActor
@Suite struct RepositoryPaletteTests {
    nonisolated static let deep = String(repeating: "d", count: 40)

    /// `/work/hello` with three commits, a tag `v1` on the newest, two files, and a commit `deep` that only an ID finds.
    static func runner() -> FakeCommandRunner {
        let history = RepositoriesStoreTests.history(count: 3)
        return FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains("ls-tree") {
                return .exited(0, stdout: "README.md\0src/a b.swift\0")
            }
            if arguments.contains("refs/tags") {
                return .exited(0, stdout: "v1\0commit\0\(String(format: "%040x", 1))\0\0\01700000000\0commit 0\n")
            }
            if arguments.contains("dddd^{commit}") {
                return .exited(0, stdout: deep + "\n")
            }
            if arguments.contains("log"), arguments.contains(deep) {
                return .exited(0, stdout: [deep, "", "Grace", "grace@example.com", "1600000000", "", "An old fix"].joined(separator: "\0") + "\0")
            }
            return try await history.run(command)
        }
    }

    @Test func aRepositoryAddsItsPlacesToThePalette() async throws {
        let repository = Repository(path: "/work/hello")
        let store = RepositoryStore(repository: repository, git: Git(runner: Self.runner()))
        await store.appeared()

        let now = store.paletteItems
        #expect(now.map(\.title) == ["Jump to HEAD", "Search History…"])

        let later = await store.readPaletteItems()
        #expect(later.map(\.title) == ["v1", "commit 0", "commit 1", "commit 2", "README.md", "a b.swift"])
        #expect(later.map(\.subtitle) == ["Tag · hello", "0000000 · Ada · hello", "0000000 · Ada · hello", "0000000 · Ada · hello", "README.md", "src/a b.swift"])
        #expect(later[1].action == .git(repository, .commit(id: String(format: "%040x", 1))))

        let palette = CommandPaletteStore(defaults: try CommandPaletteTests.defaults(#function))
        palette.open(now, repositoryName: "hello") { text in await store.paletteCommit(text) }
        #expect(palette.repositoryName == "hello")
        await palette.add(later)
        palette.query = "a b"
        #expect(palette.results.first?.item.action == .git(repository, .file(path: "src/a b.swift")))

        // An ID the loaded history doesn't hold is asked of git, and added; text that isn't hex isn't.
        palette.query = "dddd"
        for _ in 0..<100 where palette.results.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(palette.results.map(\.item.title) == ["An old fix"])
        #expect(await store.paletteCommit("main") == nil)
    }

    /// Items read after the palette opened join the ranking, keeping the selection the arrows moved to.
    @Test func addedItemsKeepTheSelection() async throws {
        let repository = Repository(path: "/work/hello")
        let palette = CommandPaletteStore(defaults: try CommandPaletteTests.defaults(#function))
        palette.open([.file("app.swift", in: repository), .file("api.swift", in: repository)])
        palette.query = "a"
        palette.moveSelection(by: 1)
        let selected = palette.selection
        await palette.add([.file("about.md", in: repository), .file("app.swift", in: repository)])
        #expect(palette.results.count == 3)
        #expect(palette.selection == selected)
    }

    /// The view acts on each request once, even for the same place twice, and only once the repository is read: an
    /// editor's link can ask before then (M8), and a blame made earlier wouldn't know its GitHub repository.
    @Test func requestsAreTakenOnceTheRepositoryIsRead() async {
        let store = RepositoryStore(repository: Repository(path: "/work/hello"), git: Git(runner: Self.runner()))
        store.request(.searchHistory)
        let first = store.paletteRequest
        store.request(.blame(path: "README.md", line: 3))
        #expect(store.paletteRequest != first)
        #expect(store.takePaletteRequest() == nil)
        #expect(store.paletteRequest != nil)

        await store.appeared()
        #expect(store.takePaletteRequest() == .blame(path: "README.md", line: 3))
        #expect(store.takePaletteRequest() == nil)
        #expect(store.paletteRequest == nil)
    }

    /// A pasted SHA, longer than the short ID the row shows, finds its commit, which comes first.
    @Test func aLongerIDFindsItsCommit() throws {
        let repository = Repository(path: "/work/hello")
        let id = "608701c6c5bd46773484866a0781c622e3bb7043685dab9fe383c1affc899fed"
        let commit = Commit(id: id, parents: [], authorName: "Ada", authorEmail: "ada@example.com", authorDate: .now, refs: [], subject: "chore: skip CI")
        let other = Commit(id: "6087" + String(repeating: "0", count: 60), parents: [], authorName: "Ada", authorEmail: "ada@example.com", authorDate: .now, refs: [],
                           subject: "608701c6 in a subject")
        let palette = CommandPaletteStore(defaults: try CommandPaletteTests.defaults(#function))
        palette.open([.commit(other, in: repository), .commit(commit, in: repository)])
        for typed in ["608701c6", "608701C6C5BD46", id] {
            palette.query = typed
            #expect(palette.results.first?.item.action == .git(repository, .commit(id: id)))
        }
        #expect(palette.results.first?.subtitleMatches == Array(0..<7))
        palette.query = "6087"
        #expect(palette.results.count == 2)
    }

    /// Items read for a palette that closed and opened again, here in another repository, don't join it.
    @Test func itemsReadForAnEarlierOpeningAreDropped() async throws {
        let first = Repository(path: "/work/first"), second = Repository(path: "/work/second")
        let palette = CommandPaletteStore(defaults: try CommandPaletteTests.defaults(#function))
        palette.open([], repositoryName: "first")
        let reading = Task { await palette.add([.file("first.swift", in: first)]) }
        await Task.yield()
        palette.open([.file("second.swift", in: second)], repositoryName: "second")
        await reading.value
        palette.query = "swift"
        #expect(palette.results.map(\.item.title) == ["second.swift"])
    }

    /// Above `syncLimit` items a key's ranking runs apart. Return straight after the key chooses from the query as
    /// typed; and after items were added, from the row the arrows moved to.
    @Test func returnChoosesFromTheQueryAsTyped() async throws {
        let repository = Repository(path: "/work/hello")
        let files = (0..<2_100).map { PaletteItem.file(String(format: "src/file%04d.swift", $0), in: repository) }
        let palette = CommandPaletteStore(defaults: try CommandPaletteTests.defaults(#function))
        palette.open(files + [.file("docs/readme.md", in: repository)])
        palette.query = "file"
        await palette.settle()
        palette.query = "readme"
        #expect(palette.choose()?.title == "readme.md")

        palette.query = "file00"
        await palette.settle()
        palette.moveSelection(by: 1)
        let moved = palette.selection
        await palette.add([.file("src/file00x.swift", in: repository)])
        #expect(palette.choose()?.id == moved)
    }
}

/// Opt-in: `AGUI_GIT_PERF_REPO=<a git/git clone> swift test -c release --filter PalettePerformanceTests`. Ranks git/git's
/// files and tags and 20,201 loaded commits, as after a deep jump, a keystroke at a time.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] != nil))
struct PalettePerformanceTests {
    @Test func rankingAKeystrokeStaysWithinAFrame() async throws {
        let repository = Repository(path: ProcessInfo.processInfo.environment["AGUI_GIT_PERF_REPO"] ?? "")
        let git = Git(runner: SubprocessRunner())
        let commits = try await git.log(repository, walk: ["--branches", "--remotes", "--"], limit: 20_201)
        var items = try await git.trackedFiles(in: repository).map { PaletteItem.file($0, in: repository) }
        items += try await git.tags(in: repository).map { PaletteItem.tag($0, in: repository) }
        items += commits.map { PaletteItem.commit($0, in: repository) }

        let palette = CommandPaletteStore(defaults: try CommandPaletteTests.defaults(#function))
        let opening = ContinuousClock.now
        palette.open([])
        let opened = ContinuousClock.now - opening
        let adding = ContinuousClock.now
        await palette.add(items)
        await palette.settle()
        let added = ContinuousClock.now - adding
        // The main actor is held only to start each key's ranking; its results arrive once it ends.
        var held: [Duration] = []
        var ranked: [Duration] = []
        for query in ["bloom", "builtin log", "v2.4", "fix rebase", "midx"] {
            palette.query = ""
            await palette.settle()
            for end in query.indices {
                let started = ContinuousClock.now
                palette.query = String(query[...end])
                held.append(ContinuousClock.now - started)
                await palette.settle()
                ranked.append(ContinuousClock.now - started)
            }
        }
        held.sort()
        ranked.sort()
        print("PALETTE items=\(items.count) open=\(opened) add=\(added) held median=\(held[held.count / 2]) max=\(held.last!) results median=\(ranked[ranked.count / 2]) p90=\(ranked[ranked.count * 9 / 10]) max=\(ranked.last!)")
        #expect(held.last! < .milliseconds(4))
        #expect(palette.results.first?.item.title.lowercased().contains("midx") == true)
    }
}
