import Foundation
import GitEngine
import Shell
import Testing
@testable import AppState

@Suite struct ReleaseNotesTests {
    static let gitHub = GitHubRepository(host: "github.com", owner: "octo", name: "app")

    /// M8 step 5: squash commits and GitHub's merges each stand for a pull request, sorted by Conventional Commit
    /// type with breaking changes first; a commit without a pull request links itself. From the review: a base merged
    /// in isn't listed, but any other merge is, a "pull request title" merge as its pull request; and only a known
    /// type, `!` or `BREAKING:` is taken off a subject.
    @Test func commitsAreGroupedByTypeWithTheirPullRequests() {
        let commits = [
            ReleaseCommit(id: String(repeating: "1", count: 40), author: "Ada", subject: "feat: repository tabs (M8 step 3a) (#118)"),
            ReleaseCommit(id: String(repeating: "2", count: 40), author: "Grace", subject: "fix(blame): a renamed file keeps its lines (#96)"),
            ReleaseCommit(id: String(repeating: "3", count: 40), isMerge: true, author: "Linus", subject: "Merge branch 'main' into topic", mergesBase: true),
            ReleaseCommit(id: String(repeating: "a", count: 40), isMerge: true, author: "Grace", subject: "feat(models): set each reviewer's model (#134)"),
            ReleaseCommit(id: String(repeating: "b", count: 40), isMerge: true, author: "Linus", subject: "Merge branch 'feature'"),
            ReleaseCommit(id: String(repeating: "c", count: 40), author: "Ada", subject: "security: escape HTML in titles (#5)"),
            ReleaseCommit(id: String(repeating: "d", count: 40), author: "Ada", subject: "BREAKING: drop macOS 14 (#77)"),
            ReleaseCommit(id: String(repeating: "4", count: 40), isMerge: true, author: "Linus", subject: "Merge pull request #42 from octo/feat/search",
                          body: "feat(search): find commits by author\n\nLonger description."),
            ReleaseCommit(id: String(repeating: "5", count: 40), author: "Ada", subject: "Update the README"),
            ReleaseCommit(id: String(repeating: "6", count: 40), author: "Ada", subject: "feat!: drop macOS 15 (#90)"),
            ReleaseCommit(id: String(repeating: "7", count: 40), author: "Grace", subject: "refactor: one engine for diffs", body: "BREAKING CHANGE: the old API is gone."),
            ReleaseCommit(id: String(repeating: "8", count: 40), author: "Ada", subject: "docs: plan BF-21 (#120)"),
        ]

        let notes = ReleaseNotes(commits, base: "v0.1.0", head: "v0.2.0", gitHub: Self.gitHub)

        #expect(notes.markdown == """
            ## v0.2.0

            Changes since v0.1.0.

            ### Breaking changes

            - drop macOS 14 ([#77](https://github.com/octo/app/pull/77)) by Ada
            - drop macOS 15 ([#90](https://github.com/octo/app/pull/90)) by Ada
            - one engine for diffs ([7777777](https://github.com/octo/app/commit/\(String(repeating: "7", count: 40)))) by Grace

            ### Features

            - repository tabs (M8 step 3a) ([#118](https://github.com/octo/app/pull/118)) by Ada
            - **models:** set each reviewer's model ([#134](https://github.com/octo/app/pull/134)) by Grace
            - **search:** find commits by author ([#42](https://github.com/octo/app/pull/42)) by Linus

            ### Fixes

            - **blame:** a renamed file keeps its lines ([#96](https://github.com/octo/app/pull/96)) by Grace

            ### Documentation

            - plan BF-21 ([#120](https://github.com/octo/app/pull/120)) by Ada

            ### Other changes

            - Merge branch 'feature' ([bbbbbbb](https://github.com/octo/app/commit/\(String(repeating: "b", count: 40)))) by Linus
            - security: escape HTML in titles ([#5](https://github.com/octo/app/pull/5)) by Ada
            - Update the README ([5555555](https://github.com/octo/app/commit/\(String(repeating: "5", count: 40)))) by Ada

            """)
        let crlf = ReleaseCommit(id: String(repeating: "9", count: 40), isMerge: true, author: "Ada", subject: "Merge pull request #9 from octo/win",
                                 body: "fix: line endings\r\n\r\nFrom Windows.")
        #expect(ReleaseNotes.entry(crlf)?.text == "line endings")
        let local = ReleaseNotes(Array(commits.prefix(1)), base: "main", head: "topic", gitHub: nil, isTruncated: true)
        #expect(local.markdown.contains("- repository tabs (M8 step 3a) (#118) by Ada"))
        #expect(local.markdown.hasSuffix("Only the newest commit is listed.\n"))
    }
}

/// Opt-in: `AGUI_NOTES_REPO=<a clone of this repository> swift test --filter ReleaseNotesLiveTests`. Release notes for
/// this repository's v0.1.0 to v0.2.0, its first public release, printed for reading.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGUI_NOTES_REPO"] != nil))
struct ReleaseNotesLiveTests {
    @Test func thisRepositorysFirstReleaseIsListed() async throws {
        let git = Git(runner: SubprocessRunner())
        let repository = try await git.inspect(URL(fileURLWithPath: ProcessInfo.processInfo.environment["AGUI_NOTES_REPO"] ?? "")).repository
        let read = try await git.releaseCommits(base: Ref(kind: .tag, name: "v0.1.0"), head: Ref(kind: .tag, name: "v0.2.0"), in: repository)
        let notes = ReleaseNotes(read.commits, base: "v0.1.0", head: "v0.2.0", gitHub: GitHubRepository(host: "github.com", owner: "quangdvn", name: "another-git-ui"))
        print(notes.markdown)
        print("notes: \(read.commits.count) commits, \(notes.entries.count) entries, \(notes.entries.count { $0.pullRequest != nil }) with a pull request")
        #expect(!read.commits.isEmpty)
        #expect(notes.entries.allSatisfy { $0.pullRequest != nil })
    }
}
