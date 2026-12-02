import AppState
import Foundation
import GitEngine
import Shell
import Testing

/// Holds commands back until it's opened.
actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting.removeAll()
    }
}

@MainActor
@Suite struct CompareStoreTests {
    nonisolated static let feature = String(repeating: "a", count: 40)
    nonisolated static let tag = String(repeating: "b", count: 40)

    /// `/work/hello` on main, with a branch `feature` and a tag `v1`: main is 2 ahead of and 1 behind either, feature
    /// forked at `Self.feature` and changed notes.txt, v1 at `Self.tag` and added tag.txt. Commands `holds` picks wait
    /// for `gate`.
    static func repository(refs: String = "refs/heads/main\0*\nrefs/heads/feature\0 \nrefs/tags/v1\0 \n", gate: Gate? = nil,
                           holds: @escaping @Sendable ([String]) -> Bool = { _ in false }) -> FakeCommandRunner {
        FakeCommandRunner { command in
            let arguments = command.arguments
            if holds(arguments) {
                await gate?.wait()
            }
            if arguments.contains("for-each-ref") {
                return .exited(0, stdout: refs)
            }
            if arguments.contains("rev-list") {
                return .exited(0, stdout: "1\t2\n")
            }
            if arguments.contains("merge-base") {
                return .exited(0, stdout: (arguments.contains("refs/tags/v1") ? tag : feature) + "\n")
            }
            if arguments.contains("diff-tree") {
                let (file, status, counts) = arguments.contains(feature) ? ("notes.txt", "M", "3\t1") : ("tag.txt", "A", "1\t0")
                if arguments.contains("--name-status") {
                    return .exited(0, stdout: "\(status)\0\(file)\0")
                }
                if arguments.contains("--numstat") {
                    return .exited(0, stdout: "\(counts)\t\(file)\0")
                }
                return .exited(0, stdout: "diff --git a/\(file) b/\(file)\n--- a/\(file)\n+++ b/\(file)\n@@ -1 +1 @@\n-a\n+b\n")
            }
            // No origin/HEAD, and no commits in the lists.
            return .exited(arguments.contains("symbolic-ref") ? 1 : 0)
        }
    }

    static func until(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    /// BF-12 (QA F5): with no base or no head, the store says why instead of comparing forever.
    @Test(arguments: [("", CompareStore.Emptiness.noCommits), ("refs/heads/main\0*\n", .onlyOneRef)])
    func aRepositoryWithNothingToCompareSaysWhy(refs: String, emptiness: CompareStore.Emptiness) async {
        let store = CompareStore(repository: Repository(path: "/work/hello"), git: Git(runner: Self.repository(refs: refs)))

        await store.load()

        #expect(store.emptiness == emptiness)
        #expect(store.comparison == nil)
        #expect(!store.isComparing)
    }

    /// BF-12 (QA F6): the counts and lists show while the files load, and a newer choice cancels the comparison before
    /// it, so its files can't land.
    @Test func theCountsComeBeforeTheFilesAndAnOlderComparisonCantLand() async throws {
        let gate = Gate()
        let runner = Self.repository(gate: gate) { $0.contains("diff-tree") && $0.contains(Self.feature) }
        let store = CompareStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        let loading = Task { await store.load() }
        try await Self.until { runner.commands.contains { $0.arguments.contains("diff-tree") } }

        #expect(store.base == Ref(kind: .branch, name: "feature"))
        #expect(store.comparison.map { [$0.ahead, $0.behind] } == [2, 1])
        #expect(store.comparison?.files == nil)
        #expect(store.isComparing)

        await store.choose(base: Ref(kind: .tag, name: "v1"))
        await gate.open()
        await loading.value

        #expect(store.comparison?.files?.map(\.path) == ["tag.txt"])
        #expect(store.comparison?.files?.first?.additions == 1)
        #expect(store.error == nil)
        #expect(!store.isComparing)
    }

    /// BF-12 (QA F6): choosing another ref clears the old comparison at once, rather than showing its numbers under the
    /// new name.
    @Test func choosingAnotherRefClearsTheOldComparison() async throws {
        let gate = Gate()
        let runner = Self.repository(gate: gate) { $0.contains("rev-list") && $0.contains { $0.hasPrefix("refs/tags/v1") } }
        let store = CompareStore(repository: Repository(path: "/work/hello"), git: Git(runner: runner))
        await store.load()
        #expect(store.comparison?.files?.map(\.path) == ["notes.txt"])

        let choosing = Task { await store.choose(base: Ref(kind: .tag, name: "v1")) }
        try await Self.until { runner.commands.contains { $0.arguments.contains("rev-list") && $0.arguments.contains { $0.hasPrefix("refs/tags/v1") } } }

        #expect(store.comparison == nil)
        #expect(store.isComparing)
        await gate.open()
        await choosing.value
        #expect(store.comparison?.files?.map(\.path) == ["tag.txt"])
    }

    /// BF-12 (QA F6): after a comparison, an empty tab gives way to the first with something in it.
    @Test func anEmptyTabGivesWayToTheFirstWithSomething() {
        #expect(CompareStore.tab(after: .ahead, ahead: 0, behind: 3, files: nil) == .behind)
        #expect(CompareStore.tab(after: .ahead, ahead: 0, behind: 0, files: nil) == .files)
        #expect(CompareStore.tab(after: .files, ahead: 2, behind: 1, files: 0) == .ahead)
        #expect(CompareStore.tab(after: .behind, ahead: 5, behind: 1, files: 3) == .behind)
        #expect(CompareStore.tab(after: .behind, ahead: 0, behind: 0, files: 0) == .behind)
    }
}
