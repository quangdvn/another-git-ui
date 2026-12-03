import Foundation
@testable import GitEngine
import Shell
import Testing

@Suite struct TagsAndFilesTests {
    let git = Git(runner: SubprocessRunner())

    /// Lightweight and annotated tags, a tag of a tree, and files with a space and an accent in their names.
    @Test func tagsAndFilesForThePalette() async throws {
        let repo = try Fixture()
        try repo.commit("one", file: "docs/My File.md", date: 1_700_000_000)
        try repo.git("tag", "v1")
        try repo.commit("two", file: "src/é.swift", date: 1_700_000_100)
        try repo.git("tag", "-a", "v2", "-m", "Release two", date: 1_700_000_200)
        try repo.git("tag", "tree-tag", "HEAD^{tree}")
        let head = try repo.git("rev-parse", "HEAD")
        let first = try repo.git("rev-parse", "HEAD~1")
        let repository = Repository(path: repo.root.path)

        #expect(try await git.tags(in: repository) == [
            Tag(name: "v2", commit: head, date: Date(timeIntervalSince1970: 1_700_000_200)),
            Tag(name: "v1", commit: first, date: Date(timeIntervalSince1970: 1_700_000_000)),
        ])
        #expect(try await git.trackedFiles(in: repository) == ["docs/My File.md", "src/é.swift"])
    }

    @Test func aBranchWithNoCommitsHasNoFilesOrTags() async throws {
        let repo = try Fixture()
        let repository = Repository(path: repo.root.path)
        #expect(try await git.trackedFiles(in: repository).isEmpty)
        #expect(try await git.tags(in: repository).isEmpty)
    }
}
