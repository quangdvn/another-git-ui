import AppKit
import AppState
import Diff
import GHAuth
import GitEngine
import GitHubAPI
import Highlight
import Shell
import Summaries
import SwiftUI
import Testing
@testable import AppUI

@MainActor
@Suite struct RepositorySnapshotTests {
    static let info = RepositoryInfo(
        repository: Repository(path: "/Users/octo/Developer/another-git-ui"),
        objectFormat: "sha256",
        head: .branch("main"),
        remotes: [Remote(name: "origin", gitHub: GitHubRepository(host: "github.com", owner: "octo", name: "another-git-ui"))]
    )

    static func commit(_ id: String, _ parents: [String], _ subject: String, _ author: String, hoursAgo: Double, refs: [Ref] = []) -> Commit {
        Commit(id: String(repeating: id, count: 32), parents: parents.map { String(repeating: $0, count: 32) }, authorName: author,
               authorEmail: "\(author.lowercased())@example.com", authorDate: Date().addingTimeInterval(-hoursAgo * 3_600), refs: refs, subject: subject)
    }

    /// main merges a feature branch, an octopus joins two more, and an unmerged branch sits on top.
    static let commits = [
        commit("e1", ["a1"], "wip: graph colors", "Grace", hoursAgo: 0.5, refs: [Ref(kind: .branch, name: "feat/colors")]),
        commit("a1", ["b2", "c3"], "Merge branch 'feat/lanes'", "Ada", hoursAgo: 1, refs: [Ref(kind: .branch, name: "main", isHead: true), Ref(kind: .remoteBranch, name: "origin/main")]),
        commit("c3", ["d4"], "feat: assign lanes in topological order", "Linus", hoursAgo: 3, refs: [Ref(kind: .branch, name: "feat/lanes")]),
        commit("b2", ["d4", "f5", "f6"], "Merge branches 'docs' and 'tests'", "Ada", hoursAgo: 5),
        commit("f6", ["d4"], "test: cover octopus merges", "Grace", hoursAgo: 7),
        commit("f5", ["d4"], "docs: describe the graph", "Linus", hoursAgo: 8),
        commit("d4", ["0a"], "fix: page with --skip", "Ada", hoursAgo: 30, refs: [Ref(kind: .tag, name: "v0.1.0")]),
        commit("0a", [], "chore: initial commit", "Ada", hoursAgo: 200),
    ]

    /// CR-09: with branches to switch to, the header's branch chip is a menu that still looks like the pill.
    @Test func branchMenuRendersInLightAndDark() throws {
        let branches = BranchList(local: [Ref(kind: .branch, name: "main", isHead: true), Ref(kind: .branch, name: "feature")],
                                  remote: [Ref(kind: .remoteBranch, name: "origin/fix")])
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = RepositoryHeader(repository: Self.info.repository, info: Self.info, isLoading: false, branches: branches, switchTo: { _ in })
                .padding(20)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 520, appearance: appearance, name: "repository-header-branch-menu-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// M7: the header's Jump… while a jump loads its commits, and the panel with the merge base's branch and a problem.
    @Test func jumpRendersInLightAndDark() throws {
        let problem = JumpProblem("feat/jump isn't on origin yet, so it has no upstream. To push it and track it, run:", command: "git push -u origin feat/jump")
        let control = JumpControl(defaultBranch: "origin/main", problem: problem, serial: 0) { _ in }
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 16) {
                RepositoryHeader(repository: Self.info.repository, info: Self.info, isLoading: true, jump: control, jumpLoading: 20_500) {}
                JumpPanel(control: control, asked: true)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(20)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 720, appearance: appearance, name: "repository-jump-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// M7 step 3: a row's menu offers its branches as a focus, and every branch back while focused.
    @Test func aRowOffersItsBranchesAsAFocus() {
        let refs = [Ref(kind: .branch, name: "main", isHead: true), Ref(kind: .remoteBranch, name: "origin/main"), Ref(kind: .tag, name: "v1")]
        let all = GraphFocusMenu(scope: .all) { _ in }
        #expect(all.items(for: refs).map(\.title) == ["Focus on main", "Focus on origin/main"])
        let onMain = GraphFocusMenu(scope: .branch(Ref(kind: .branch, name: "main"))) { _ in }
        #expect(onMain.items(for: refs).map(\.title) == ["Focus on origin/main", "Show All Branches"])
        #expect(onMain.title(head: .branch("main")) == "main")
        #expect(GraphFocusMenu(scope: .head) { _ in }.title(head: .detached(String(repeating: "ab", count: 20))) == "HEAD at abababa")
    }

    /// M7 step 3: the header's Focus menu while focused on one branch.
    @Test func focusMenuRendersInLightAndDark() throws {
        let menu = GraphFocusMenu(scope: .branch(Ref(kind: .branch, name: "feat/graph-focus"))) { _ in }
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = RepositoryHeader(repository: Self.info.repository, info: Self.info, isLoading: false, focus: menu) {}
                .padding(20)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 720, appearance: appearance, name: "repository-focus-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// CR-05, CR-06 and BF-09: the sidebar's repositories with a pinned one, the toolbar's account group open, and the
    /// Other GitHub and Local only groups folded, light and dark. A sidebar `List` draws only through a window.
    @Test func sidebarGroupsRenderInLightAndDark() throws {
        let octo = AccountID(host: "github.com", login: "octo-one")
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = List {
                Section("Repositories") {
                    RepositoryRow(repository: Repository(path: "/Users/octo/src/reverb"), isPinned: true, account: octo, avatarURL: nil, togglePin: {})
                    DisclosureGroup(isExpanded: .constant(true)) {
                        RepositoryRow(repository: Repository(path: "/Users/octo/src/gateway"), isPinned: false, account: nil, avatarURL: nil, togglePin: {})
                    } label: {
                        RepositoryGroupHeader(kind: .account(octo), avatarURL: nil, isShown: true, count: 1)
                    }
                    DisclosureGroup(isExpanded: .constant(false)) {
                        EmptyView()
                    } label: {
                        RepositoryGroupHeader(kind: .other, avatarURL: nil, count: 2)
                    }
                    DisclosureGroup(isExpanded: .constant(false)) {
                        EmptyView()
                    } label: {
                        RepositoryGroupHeader(kind: .localOnly, avatarURL: nil, count: 1)
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(height: 230)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 260, appearance: appearance, name: "sidebar-groups-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// BF-18: the row that stands in for the repositories at launch.
    /// BF-21: a repository selected in the update that changes the sidebar's rows threw the outline's rows out of
    /// step, so the list is shown it only once those rows have settled. A section of the inbox has no such rows.
    @Test func aRepositoryIsShownSelectedOnceItsRowsSettle() {
        let repository = Repository(path: "/work/hello")
        let loading = SidebarRows(isGrouping: true, pinned: [], groups: [])
        let grouped = SidebarRows(isGrouping: false, pinned: [repository], groups: [])
        #expect(RootView.shownSelection(.repository(repository), rows: grouped, settled: loading) == nil)
        #expect(RootView.shownSelection(.repository(repository), rows: grouped, settled: nil) == nil)
        #expect(RootView.shownSelection(.repository(repository), rows: grouped, settled: grouped) == .repository(repository))
        #expect(RootView.shownSelection(.inbox(.assigned), rows: grouped, settled: loading) == .inbox(.assigned))
    }

    @Test func sidebarLoadingRowRendersInLightAndDark() throws {
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = List {
                Section("Repositories") {
                    RepositoriesLoadingRow()
                }
            }
            .listStyle(.sidebar)
            .frame(height: 90)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 260, appearance: appearance, name: "sidebar-loading-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// CR-13: a commit row offers one item per pull request, so a branch and its upstream share one; Create names its
    /// branch; an unpushed branch or a tag offers nothing.
    @Test func aRowOffersOneItemPerPullRequest() {
        let pullRequest = BranchPullRequestStatus.pullRequest(BranchPullRequest(number: 8, title: "Graph", url: URL(string: "https://github.com/octo/app/pull/8")!, state: .open))
        let create = BranchPullRequestStatus.create(URL(string: "https://github.com/octo/app/compare/main...topic?expand=1")!)
        let refs = [Ref(kind: .branch, name: "feature", isHead: true), Ref(kind: .remoteBranch, name: "origin/feature"),
                    Ref(kind: .remoteBranch, name: "origin/topic"), Ref(kind: .branch, name: "spike"), Ref(kind: .tag, name: "v1")]
        let menu = BranchPullRequestMenu(statuses: [refs[0]: pullRequest, refs[1]: pullRequest, refs[2]: create, refs[3]: .notOnGitHub], open: { _ in })

        #expect(menu.actions(for: refs).map(\.title) == ["Open Pull Request #8", "Create Pull Request for origin/topic…"])
    }

    /// CR-13: the pull request chip in each of its forms, after the branch, light and dark.
    @Test func pullRequestChipsRenderInLightAndDark() throws {
        let url = URL(string: "https://github.com/octo/another-git-ui/pull/42")!
        let statuses: [BranchPullRequestStatus] = [
            .pullRequest(BranchPullRequest(number: 42, title: "Graph", url: url, state: .open)),
            .pullRequest(BranchPullRequest(number: 41, title: "Draft", url: url, state: .draft)),
            .pullRequest(BranchPullRequest(number: 40, title: "Merged", url: url, state: .merged)),
            .pullRequest(BranchPullRequest(number: 39, title: "Closed", url: url, state: .closed)),
            .create(url),
            .notOnGitHub,
        ]
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 8) {
                ForEach(statuses.indices, id: \.self) { index in
                    HStack(spacing: 6) {
                        HeadPill(head: .branch("feat/graph"))
                        BranchPullRequestChip(status: statuses[index], open: nil)
                    }
                }
            }
            .padding(20)
            .frame(width: 360, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let file = try Snapshot.writeHosted(view, width: 360, appearance: appearance, name: "branch-pull-request-chips-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func rendersInLightAndDark() throws {
        var layout = GraphLayout()
        let rows = zip(Self.commits, layout.add(Self.commits)).map(HistoryRow.init)
        let columns = rows.map(\.graph.width).max() ?? 1
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                RepositoryHeader(repository: Self.info.repository, info: Self.info, isLoading: false)
                    .padding(20)
                Rectangle().fill(Theme.border).frame(height: 1)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { HistoryRowView(row: $0, columns: columns) }
                }
                .padding(.vertical, 8)
            }
            .frame(width: 720, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "repository-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// M7 step 2: main one commit ahead of origin/main and one behind, with the commits marked; a branch with no
    /// upstream, and one whose upstream is gone; each row's change size.
    @Test func graphStateRendersInLightAndDark() throws {
        let commits = [
            Self.commit("c9", ["b8"], "fix: keep lanes stable while scrolling", "Linus", hoursAgo: 1, refs: [Ref(kind: .remoteBranch, name: "origin/main")]),
            Self.commit("d7", ["b8"], "feat: mark unpushed commits", "Ada", hoursAgo: 2, refs: [Ref(kind: .branch, name: "main", isHead: true)]),
            Self.commit("b8", ["a1"], "docs: describe ahead and behind", "Grace", hoursAgo: 5),
            Self.commit("e6", ["a1"], "wip: change sizes", "Grace", hoursAgo: 8, refs: [Ref(kind: .branch, name: "feat/sizes")]),
            Self.commit("a1", [], "chore: initial commit", "Ada", hoursAgo: 30, refs: [Ref(kind: .branch, name: "release"), Ref(kind: .tag, name: "v0.4.0")]),
        ]
        var layout = GraphLayout()
        let rows = zip(commits, layout.add(commits)).map(HistoryRow.init)
        let columns = rows.map(\.graph.width).max() ?? 1
        let tracking: [String: BranchTracking] = [
            "main": .tracking(upstream: "origin/main", ahead: 1, behind: 1),
            "feat/sizes": .noUpstream,
            "release": .gone(upstream: "origin/release"),
        ]
        let marks: [String: RowMark] = [rows[0].id: .unpulled(upstream: "origin/main"), rows[1].id: .unpushed(upstream: "origin/main")]
        let sizes = [ChangeSize(added: 12, deleted: 3, files: 2), ChangeSize(added: 48, deleted: 0, files: 3), ChangeSize(added: 6, deleted: 6, files: 1),
                     ChangeSize(added: 220, deleted: 41, files: 9), ChangeSize(added: 1_034, deleted: 0, files: 27)]
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                RepositoryHeader(repository: Self.info.repository, info: Self.info, isLoading: false, headTracking: tracking["main"])
                    .padding(20)
                Rectangle().fill(Theme.border).frame(height: 1)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        HistoryRowView(row: row, columns: columns, tracking: tracking, mark: marks[row.id], size: sizes[index])
                    }
                }
                .padding(.vertical, 8)
            }
            .frame(width: 720, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "repository-state-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// M7 step 4: the "Working changes" row above HEAD's commit: in HEAD's column at a branch's tip, and in the next
    /// free column when a newer commit's line comes down into HEAD.
    @Test func workingChangesRowRendersInLightAndDark() throws {
        let status = WorkingStatus(staged: 2, unstaged: 1, untracked: 3)
        let head = Ref(kind: .branch, name: "main", isHead: true)
        for (scenario, upstreamParent) in [("tip", "b8"), ("behind", "d7")] {
            let commits = [
                Self.commit("c9", [upstreamParent], "fix: keep lanes stable while scrolling", "Linus", hoursAgo: 1, refs: [Ref(kind: .remoteBranch, name: "origin/main")]),
                Self.commit("d7", ["b8"], "feat: mark unpushed commits", "Ada", hoursAgo: 2, refs: [head]),
                Self.commit("b8", ["a1"], "docs: describe ahead and behind", "Grace", hoursAgo: 5),
                Self.commit("a1", [], "chore: initial commit", "Ada", hoursAgo: 30),
            ]
            var layout = GraphLayout()
            let rows = zip(commits, layout.add(commits)).map(HistoryRow.init)
            let working = WorkingRow(status: status, headID: rows[1].id, graph: rows[1].graph.workingRowAbove())
            let columns = max(rows.map(\.graph.width).max() ?? 1, working.graph.width)
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        if row.id == working.headID {
                            WorkingChangesRowView(working: working, columns: columns, isSelected: true)
                        }
                        HistoryRowView(row: row, columns: columns, workingLine: row.id == working.headID ? working.graph.lane : nil)
                    }
                }
                .padding(.vertical, 8)
                .frame(width: 560, alignment: .leading)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                let url = try Snapshot.write(view, appearance: appearance, name: "working-row-\(scenario)-\(suffix)")
                #expect(FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    /// M7 step 4: the working changes' detail: the counts, then what's staged, what isn't and what's untracked, a partly
    /// staged file in both of the first two.
    @Test func workingChangesDetailRendersInLightAndDark() async throws {
        let path = "Sources/GitEngine/WorkingChanges.swift"
        let staged = [
            ChangedFile(path: path, status: .modified, hunks: UnifiedDiff.parse("""
            @@ -10,3 +10,4 @@ extension Git {
                 public func workingStatus(in repository: Repository) async throws -> WorkingStatus {
            -        Self.parseStatus(try await run(["status"], in: repository).stdout)
            +        // Never takes index.lock.
            +        Self.parseStatus(try await run(["status", "--porcelain=v2", "-z"], in: repository).stdout)
                 }
            """)),
            ChangedFile(path: "Docs/notes.md", previousPath: "notes.md", status: .renamed, hunks: []),
        ]
        let unstaged = [
            ChangedFile(path: path, status: .modified, hunks: UnifiedDiff.parse("""
            @@ -20,3 +20,3 @@ extension Git {
                 static let untrackedFileLimit = 256 * 1024
            -    static let untrackedTotal = 2 * 1024 * 1024
            +    static let untrackedTotal = 4 * 1024 * 1024
             }
            """)),
            ChangedFile(path: "Assets/logo.png", status: .modified, additions: 0, deletions: 0, isBinary: true),
        ]
        let untracked = [
            ChangedFile(path: "scratch.txt", status: .added, hunks: UnifiedDiff.parse("@@ -0,0 +1,2 @@\n+try the dashed node\n+and the row's counts\n")),
            ChangedFile(path: "drafts/", status: .added, hunks: []),
        ]
        var sections: [(title: String, items: [DiffItem], syntax: [String: [Int: [SyntaxToken]]], count: Int)] = []
        for (title, files) in [("Staged", staged), ("Not staged", unstaged), ("Untracked", untracked)] {
            let shown = files.map(PullRequestFile.init(changed:))
            var syntax: [String: [Int: [SyntaxToken]]] = [:]
            for file in files where file.path.hasSuffix(".swift") {
                syntax[file.path] = await SyntaxHighlighter.shared.highlight(file.hunks ?? [], as: .swift)
            }
            sections.append((title, DiffItem.make(shown, layout: .unified, toggled: []), syntax, files.count))
        }
        let all = (staged + unstaged + untracked).map(PullRequestFile.init(changed:))
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            // The three diffs' rows in one stack, as in the view; a plain one, since a lazy stack outside a scroll view
            // makes only the rows of its first screen.
            let view = VStack(alignment: .leading, spacing: 0) {
                WorkingChangesHeader(title: "Uncommitted changes on main", status: WorkingStatus(staged: 2, unstaged: 2, untracked: 2), explain: {})
                    .padding(20)
                ChangesBar(files: all, fileCount: 5, layout: .constant(.unified))
                Rectangle().fill(Theme.border).frame(height: 1)
                ForEach(sections, id: \.title) { section in
                    WorkingChangesSectionHeading(title: section.title, count: section.count)
                    DiffRows(items: section.items, layout: .unified, toggle: { _ in }, openOnGitHub: nil, syntax: section.syntax) { _ in
                        EmptyView()
                    } composer: { _, _ in
                        EmptyView()
                    }
                    .rows
                }
            }
            .padding(.bottom, 24)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 760, appearance: appearance, name: "working-changes-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// M7 step 5: the links in a row's subject, and a number's popover: a merged pull request of the repository, an open
    /// issue, a number nothing has, and one still being looked up.
    @Test func autolinksRenderInLightAndDark() throws {
        let gitHub = GitHubRepository(host: "github.com", owner: "octo", name: "another-git-ui")
        let store = RepositoryStore(repository: Self.info.repository, git: Git(runner: FakeCommandRunner { _ in .exited(0) }))
        let context = AutolinkContext(store: store, linker: Autolinker(repository: gitHub), openCommit: { _ in }, openReference: { _ in })
        let commit = Self.commit("b5", ["a4"], "feat: link #106, GH-7 and 1a2b3c4d in messages (#112)", "Ada", hoursAgo: 1,
                                 refs: [Ref(kind: .branch, name: "feat/autolinks", isHead: true)])
        let row = HistoryRow(commit: commit, graph: GraphRow(lane: 0, outgoing: [0]))
        let reference = { (owner: String, name: String, number: Int) in IssueReference(owner: owner, name: name, number: number) }
        let popovers: [(IssueReference, ReferenceLookup?)] = [
            (reference("octo", "another-git-ui", 106), .found(ReferenceSummary(kind: .pullRequest, number: 106, title: "feat: the graph opens at HEAD, and jumps anywhere (M7 step 1)",
                                                                               url: URL(string: "https://github.com/octo/another-git-ui/pull/106")!, state: .merged))),
            (reference("octo", "another-git-ui", 7), .found(ReferenceSummary(kind: .issue, number: 7, title: "Show the uncommitted changes in the graph",
                                                                             url: URL(string: "https://github.com/octo/another-git-ui/issues/7")!, state: .open))),
            (reference("apple", "swift", 999_999), .missing),
            (reference("octo", "another-git-ui", 112), .loading),
        ]
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 12) {
                HistoryRowView(row: row, columns: 1)
                ForEach(popovers, id: \.0) { reference, lookup in
                    ReferencePopover(reference: reference, repository: gitHub, lookup: lookup, open: {})
                        .background(Theme.surface, in: .rect(cornerRadius: 12))
                }
            }
            .padding(16)
            .background(Theme.canvas)
            .environment(\.autolinks, context)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            // Hosted, so the spinner and the button are drawn.
            let url = try Snapshot.writeHosted(view, width: 520, appearance: appearance, name: "autolinks-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func commitDetailRendersInLightAndDark() async throws {
        let commit = Self.commits[2]
        let hunks = UnifiedDiff.parse("""
        @@ -1,5 +1,7 @@
         public struct GraphLayout: Sendable {
        -    private var lanes: [String] = []
        +    /// Lanes from this one on share the overflow column.
        +    public let maxLanes: Int
        +    private var lanes: [String?] = []

             public init() {}
         }
        """)
        let detail = CommitDetail(
            body: "Each lane remembers the commit it expects next, so a branch rejoins where it forked.",
            committerName: "GitHub", committerEmail: "noreply@github.com", committerDate: Date().addingTimeInterval(-9_000),
            files: [ChangedFile(path: "Sources/GitEngine/GraphLayout.swift", status: .modified, hunks: hunks), ChangedFile(path: "Assets/graph.png", status: .added)]
        )
        let files = detail.files.map(PullRequestFile.init(changed:))
        let items = DiffItem.make(files, layout: .unified, toggled: [])
        let syntax = [files[0].path: await SyntaxHighlighter.shared.highlight(hunks, as: .swift)]
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                CommitHeader(commit: commit, detail: detail, openOnGitHub: nil)
                    .padding(20)
                ChangesBar(files: files, layout: .constant(.unified))
                Rectangle().fill(Theme.border).frame(height: 1)
                DiffRows(items: items, layout: .unified, toggle: { _ in }, openOnGitHub: nil, syntax: syntax) { _ in
                    EmptyView()
                } composer: { _, _ in
                    EmptyView()
                }
            }
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 760, appearance: appearance, name: "commit-detail-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// BF-07: the HEAD ring in the first lane is drawn in full. It's mirror-symmetric around its node, where the graph's
    /// edge used to cut its left side off. The node's centre comes from the cell's width, so this also runs on the old code.
    @Test func theHeadRingInTheFirstLaneIsWhole() throws {
        let scale: CGFloat = 4
        let renderer = ImageRenderer(content: GraphCell(row: GraphRow(lane: 0, incoming: [0], outgoing: [0]), columns: 2, isHead: true)
            .frame(height: GraphCell.rowHeight))
        renderer.scale = scale
        let image = try #require(renderer.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        func alpha(_ x: Int) -> Int {
            x < 0 || x >= width ? 0 : Int(pixels[(height / 2 * width + x) * 4 + 3])
        }
        let margin = (CGFloat(width) / scale - GraphCell.laneWidth * 2) / 2
        let centre = Int(((margin + GraphCell.laneWidth / 2) * scale).rounded())
        // The centre falls between two pixels, so pixel `centre + k` mirrors `centre - 1 - k`.
        let reach = Int(9 * scale)
        #expect((0..<reach).contains { alpha(centre + $0) > 128 }, "the ring is drawn")
        for offset in 0..<reach {
            #expect(abs(alpha(centre - 1 - offset) - alpha(centre + offset)) < 40, "at \(offset) px from the centre")
        }
    }

    @Test func flowLayoutMovesWholeItemsToTheNextRow() {
        let flow = FlowLayout(spacing: 10, lineSpacing: 6) {
            ForEach(0..<3, id: \.self) { _ in Color.clear.frame(width: 100, height: 20) }
        }
        #expect(NSHostingView(rootView: flow.frame(width: 400)).fittingSize.height == 20)
        // Two items fit in 250 pt; the third starts a row instead of shrinking.
        #expect(NSHostingView(rootView: flow.frame(width: 250)).fittingSize.height == 46)
        #expect(NSHostingView(rootView: flow.frame(width: 90)).fittingSize.height == 72)
        // A capped view keeps its own width when that's smaller.
        #expect(NSHostingView(rootView: CappedWidth(maxWidth: 220) { Text("main").fixedSize() }).fittingSize.width < 60)
        // A longer one truncates within the cap (at a character boundary, so just under it).
        let capped = NSHostingView(rootView: CappedWidth(maxWidth: 220) { Text(String(repeating: "long-name/", count: 20)).lineLimit(1) }).fittingSize
        #expect((180...220).contains(capped.width))
    }

    /// BF-05: in the narrowest detail pane the changes bar stays one row; its counts never break across lines.
    @Test func theChangesBarStaysOneRowWhenNarrow() {
        let files = (0..<25).map { PullRequestFile(path: "Sources/File\($0).swift", previousPath: nil, status: "modified", additions: 719, deletions: 69, hunks: []) }
        func height(_ width: CGFloat) -> CGFloat {
            NSHostingView(rootView: ChangesBar(files: files, layout: .constant(.unified)).frame(width: width)).fittingSize.height
        }
        #expect(height(SplitWidths.detail) == height(900))
    }

    /// BF-14: in the narrowest detail pane the changes bar keeps its short label whole ("25 files", never "25…"), giving up
    /// the line counts when they don't fit beside it, light and dark.
    @Test func theChangesBarKeepsItsShortLabelWhole() throws {
        func files(_ count: Int, additions: Int, deletions: Int) -> [PullRequestFile] {
            (0..<count).map { PullRequestFile(path: "Sources/File\($0).swift", previousPath: nil, status: "modified", additions: additions, deletions: deletions, hunks: []) }
        }
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(spacing: 0) {
                ChangesBar(files: files(25, additions: 719, deletions: 69), layout: .constant(.unified))
                Rectangle().fill(Theme.border).frame(height: 1)
                ChangesBar(files: files(3, additions: 4, deletions: 1), layout: .constant(.split))
            }
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: SplitWidths.detail, appearance: appearance, name: "changes-bar-narrowest-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// BF-01: at any width, ref names, the commit ID and the parents stay on one line each.
    @Test func commitHeaderReflowsAtNarrowWidths() throws {
        let commit = Self.commit("c7", ["26"], "docs: record the local install recipe and pruning after merges", "Ada", hoursAgo: 0.1, refs: [
            Ref(kind: .branch, name: "docs/install-and-prune", isHead: true),
            Ref(kind: .remoteBranch, name: "origin/docs/install-and-prune"),
            Ref(kind: .tag, name: "v0.1.0-a-very-long-release-candidate-tag-name-for-testing"),
        ])
        let detail = CommitDetail(
            body: "- Skill xcode-build-test: installing a Release build for daily use.\n- AGENTS.md: run git fetch --prune after a squash merge.",
            committerName: "Ada", committerEmail: "ada@example.com", committerDate: Date(), files: []
        )
        for width in [360.0, 560, 900] {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = CommitHeader(commit: commit, detail: detail, openOnGitHub: {}, explain: {})
                    .padding(20)
                    .frame(width: width, alignment: .leading)
                    .background(Theme.canvas)
                    .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                let url = try Snapshot.write(view, appearance: appearance, name: "commit-header-\(Int(width))-\(suffix)")
                #expect(FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    @Test func scopedHistoryRendersInLightAndDark() throws {
        let renamed = ChangedFile(path: "Sources/GitEngine/GraphLayout.swift", previousPath: "Sources/GitEngine/Lanes.swift", status: .renamed)
        let revisions = [
            (Self.commits[2], ChangedFile(path: renamed.path, status: .modified)),
            (Self.commits[4], renamed),
            (Self.commits[7], ChangedFile(path: "Sources/GitEngine/Lanes.swift", status: .added)),
        ]
        let hunks = UnifiedDiff.parse("""
        @@ -12,2 +12,2 @@ public struct GraphLayout: Sendable {
        -    public static let defaultMaxLanes = 8
        +    public static let defaultMaxLanes = 12
        """)
        let file = PullRequestFile(path: renamed.path, previousPath: nil, status: "modified", additions: 1, deletions: 1, hunks: hunks)
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(revisions, id: \.0.id) { commit, change in
                        ScopedRow(commit: commit, note: ScopedHistoryView.note(change), isSelected: commit.id == revisions[0].0.id) {}
                    }
                }
                .padding(.vertical, 8)
                Rectangle().fill(Theme.border).frame(height: 1)
                CommitHeader(commit: Self.commits[2], detail: nil, openOnGitHub: nil)
                    .padding(20)
                DiffRows(items: DiffItem.make([file], layout: .unified, toggled: []), layout: .unified, toggle: { _ in }, openOnGitHub: nil) { _ in
                    EmptyView()
                } composer: { _, _ in
                    EmptyView()
                }
            }
            .frame(width: 720, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "scoped-history-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func blameRendersInLightAndDark() async throws {
        func commit(_ id: String, _ summary: String, _ author: String, daysAgo: Double) -> BlameCommit {
            let date = Date().addingTimeInterval(-daysAgo * 86_400)
            return BlameCommit(id: String(repeating: id, count: 32), authorName: author, authorEmail: "", authorDate: date, committerDate: date, summary: summary)
        }
        let old = commit("0a", "chore: initial commit", "Ada", daysAgo: 400)
        let lanes = commit("c3", "feat: assign lanes in topological order", "Linus", daysAgo: 30)
        let limit = commit("d4", "fix: fold lanes past the limit", "Grace", daysAgo: 1)
        let lines = [
            "public struct GraphLayout: Sendable {",
            "    public let maxLanes: Int",
            "    private var lanes: [String?] = []",
            "",
            "    public static let defaultMaxLanes = 12",
            "}",
        ]
        let owners = [old, lanes, lanes, old, limit, old]
        let ages = Git.ageLevels([old, lanes, limit])
        let pullRequests = [
            lanes.id: CommitPullRequest(number: 3335, title: "feat: commit graph with lanes", url: URL(string: "https://github.com/octo/app/pull/3335")!, state: "MERGED"),
            limit.id: CommitPullRequest(number: 16, title: "fix: fold lanes", url: URL(string: "https://github.com/octo/app/pull/16")!, state: "MERGED"),
        ]
        let tokens = await SyntaxHighlighter.shared.highlight(lines.joined(separator: "\n"), as: .swift)
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Spacer()
                    AgeLegend()
                }
                .padding(12)
                ForEach(lines.indices, id: \.self) { index in
                    BlameLineRow(
                        number: index + 1, text: lines[index], tokens: tokens[index],
                        owner: BlameRun(commit: owners[index], lines: (index + 1)..<(index + 2), path: index == 0 ? "Lanes.swift" : "GraphLayout.swift"),
                        startsBlock: index == 0 || owners[index].id != owners[index - 1].id,
                        age: ages[owners[index].id], pullRequest: pullRequests[owners[index].id], currentPath: "GraphLayout.swift",
                        // The line an editor's link asked for (M8).
                        isMarked: index == 4
                    ) { _ in }
                }
            }
            .padding(.bottom, 8)
            .frame(width: 900, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "blame-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// BF-14: blame's gutter shows a pull request's number as it is, where an `Int` in a localized string was grouped
    /// for the locale ("#3,335").
    @Test func blameShowsPullRequestNumbersAsTheyAre() {
        let pullRequest = CommitPullRequest(number: 3335, title: "Lanes", url: URL(string: "https://github.com/octo/app/pull/3335")!, state: "MERGED")
        #expect(BlameLineRow.number(pullRequest) == "#3335")
    }

    @Test func compareRendersInLightAndDark() throws {
        let hunks = UnifiedDiff.parse("""
        @@ -0,0 +1,3 @@
        +struct CompareView: View {
        +    let store: CompareStore
        +}
        """)
        let comparison = Comparison(
            ahead: 2, behind: 1, aheadCommits: [Self.commits[2], Self.commits[4]], behindCommits: [Self.commits[0]],
            mergeBase: Self.commits[0].id,
            files: [ChangedFile(path: "Sources/AppUI/CompareView.swift", status: .added, hunks: hunks),
                    ChangedFile(path: "Assets/icon.png", status: .added, isBinary: true)]
        )
        let files = (comparison.files ?? []).map(PullRequestFile.init(changed:))
        let (base, head) = (Ref(kind: .remoteBranch, name: "origin/main"), Ref(kind: .branch, name: "feat/compare", isHead: true))
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = VStack(alignment: .leading, spacing: 0) {
                CompareSummary(comparison: comparison, base: base, head: head, tab: .constant(.ahead))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                Rectangle().fill(Theme.border).frame(height: 1)
                ForEach(comparison.aheadCommits) { commit in
                    ScopedRow(commit: commit, note: nil, isSelected: commit.id == comparison.aheadCommits.first?.id) {}
                }
                Rectangle().fill(Theme.border).frame(height: 1)
                DiffRows(items: DiffItem.make(files, layout: .unified, toggled: []), layout: .unified, toggle: { _ in }, openOnGitHub: nil) { _ in
                    EmptyView()
                } composer: { _, _ in
                    EmptyView()
                }
                // BF-12: while comparing, and with nothing to compare.
                Rectangle().fill(Theme.border).frame(height: 1)
                CompareSummary(comparison: nil, base: base, head: head, tab: .constant(.ahead))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                CompareEmptyNote(emptiness: .onlyOneRef)
                    .frame(height: 80)
            }
            .frame(width: 760, alignment: .leading)
            .background(Theme.canvas)
            .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.write(view, appearance: appearance, name: "compare-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// BF-12 (QA F6): the sentence groups its counts as the tabs do, and says "Comparing…" until the comparison arrives;
    /// the Files tab has no count until the files load.
    @Test func compareSummaryGroupsItsCounts() {
        let (base, head) = (Ref(kind: .tag, name: "v2.0.0"), Ref(kind: .branch, name: "main", isHead: true))
        let comparison = Comparison(ahead: 3609, behind: 0, aheadCommits: [], behindCommits: [], mergeBase: Self.commits[0].id)

        #expect(CompareSummary.sentence(comparison, base: base, head: head) == "main is \(3609.formatted()) commits ahead of and 0 behind v2.0.0.")
        #expect(CompareSummary.sentence(nil, base: base, head: head) == "Comparing…")
        #expect(CompareSummary.filesLabel(nil) == "Files")
    }

    /// M8 step 1: the search field above the history, and what a content search found, as rows like the graph's.
    @Test func historySearchRendersInLightAndDark() async throws {
        let now = Int(Date.now.timeIntervalSince1970)
        let found = [
            ("c3", "Ada", now - 3_600, "HEAD -> refs/heads/main", "refactor: drop merge_commit_sha from the pull request summary (#41)"),
            ("b2", "Grace", now - 86_400 * 3, "tag: refs/tags/v0.2.0", "feat: show merge_commit_sha in the merge box (#22)"),
            ("a1", "Ada", now - 86_400 * 40, "", "feat: read merge_commit_sha from the REST API"),
        ].map { "\($0.0)\0\0\($0.1)\0\($0.1.lowercased())@example.com\0\($0.2)\0\($0.3)\0\($0.4)" }.joined(separator: "\0")
        let search = HistorySearchStore(git: Git(runner: FakeCommandRunner { _ in .exited(0, stdout: found) }), makeSearchAsker: { SnapshotAsker() }, parts: 1)
        search.source = { (Self.info.repository, ["--branches", "--remotes", "--"]) }
        search.text = "change:merge_commit_sha author:ada"
        search.submit()
        for _ in 0..<200 where search.isSearching {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(HistorySearchResults.status(search) == "3 commits")
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = SearchSnapshotHost(search: search, selection: search.results.first?.id)
                .frame(height: 300)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let url = try Snapshot.writeHosted(view, width: 520, appearance: appearance, name: "history-search-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    /// `Self.info`'s repository, for the tabs (M8 step 3): branches in every state, annotated and lightweight tags,
    /// and worktrees, one of them the app's for a pull request.
    static func tabsRunner(now: Int) -> FakeCommandRunner {
        let path = Self.info.repository.path
        let id: @Sendable (String) -> String = { String(repeating: $0, count: 64) }
        let branches: [(ref: String, head: String, upstream: String, track: String, worktree: String, commit: String, age: Int, author: String, subject: String)] = [
            ("refs/heads/main", "*", "origin/main", "", path, "a", 3_600, "Ada", "Merge pull request #42 from octo/feat/tabs"),
            ("refs/heads/feat/tabs", " ", "origin/feat/tabs", "ahead 2, behind 1", "", "b", 7_200, "Ada", "feat: repository tabs"),
            ("refs/heads/fix/blame", " ", "", "", path + "-blame", "c", 86_400, "Grace", "fix: blame a renamed file"),
            ("refs/heads/spike", " ", "origin/spike", "gone", "", "d", 86_400 * 9, "Linus", "wip: try a treemap"),
            ("refs/remotes/origin/HEAD", " ", "", "", "", "a", 3_600, "Ada", "Merge pull request #42 from octo/feat/tabs"),
            ("refs/remotes/origin/main", " ", "", "", "", "a", 3_600, "Ada", "Merge pull request #42 from octo/feat/tabs"),
            ("refs/remotes/origin/feat/tabs", " ", "", "", "", "f", 10_800, "Ada", "feat: repository tabs"),
            ("refs/remotes/origin/feat/releases", " ", "", "", "", "e", 86_400 * 2, "Grace", "feat: release notes for a range"),
        ]
        let infos = branches.map { [$0.ref, $0.head, $0.upstream, $0.track, $0.worktree, id($0.commit), String(now - $0.age), $0.author, $0.subject].joined(separator: "\0") + "\n" }
        let list = branches.map { [$0.ref, $0.head, $0.upstream.isEmpty ? "" : "refs/remotes/\($0.upstream)"].joined(separator: "\0") + "\n" }
        let tracking = branches.filter { $0.ref.hasPrefix("refs/heads/") }.map { [$0.ref, $0.upstream, $0.track].joined(separator: "\0") + "\n" }
        let tags = [
            "v0.6.0-rc.1\0tag\0\(id("1"))\0commit\0\(id("b"))\0\(now - 1_800)\0Another Git UI 0.6.0-rc.1",
            "v0.5.0\0tag\0\(id("2"))\0commit\0\(id("a"))\0\(now - 86_400 * 2)\0Another Git UI 0.5.0",
            "v0.4.0\0tag\0\(id("3"))\0commit\0\(id("c"))\0\(now - 86_400 * 6)\0Another Git UI 0.4.0",
            "first-light\0commit\0\(id("d"))\0\0\0\(now - 86_400 * 40)\0chore: initial commit",
        ].map { $0 + "\n" }
        let stashes = "stash@{0}\0\(id("5"))\0\(id("a")) \(id("6"))\0\(now - 1_200)\0On main: try a denser tab bar\0"
            + "stash@{1}\0\(id("8"))\0\(id("b")) \(id("9")) \(id("4"))\0\(now - 86_400 * 3)\0WIP on feat/tabs: bbbbbbb feat: repository tabs\0"
        let people: [(name: String, email: String, commits: Int, age: Int)] = [
            ("Ada", "ada@example.com", 214, 3_600), ("Grace", "grace@example.com", 87, 86_400), ("Linus", "linus@example.com", 9, 86_400 * 40),
        ]
        let contributors = people.flatMap { person in
            (0..<person.commits).map { index in "\(id("c"))\0\(person.name)\0\(person.email)\0\(now - person.age - index * 60)\n" }
        }.joined()
        let worktrees = "worktree \(path)\0HEAD \(id("a"))\0branch refs/heads/main\0\0" +
            "worktree \(path)-blame\0HEAD \(id("c"))\0branch refs/heads/fix/blame\0\0" +
            "worktree /Users/octo/Library/Application Support/AnotherGitUI/Worktrees/another-git-ui/pr-44\0HEAD \(id("e"))\0detached\0\0"
        return FakeCommandRunner { command in
            let arguments = command.arguments
            let output: String = switch true {
            case arguments.contains("--show-toplevel"): "false\nsha256\n\(path)/.git\n\(path)\n"
            case arguments.contains("refs/remotes/origin/HEAD"): "refs/remotes/origin/main\n"
            case arguments.contains("symbolic-ref"): "main\n"
            case arguments.contains("--verify"): id("a") + "\n"
            case arguments.contains(#"^remote\..+\.url$"#): "remote.origin.url\nhttps://github.com/octo/another-git-ui.git\0"
            case arguments.contains { $0.contains("%(authorname)") }: infos.joined()
            case arguments.contains("--format=%(refname)%00%(HEAD)%00%(upstream)"): list.joined()
            case arguments.contains("--format=%(refname)%00%(upstream:short)%00%(upstream:track,nobracket)"): tracking.joined()
            case arguments.contains { $0.contains("%(contents:subject)") }: tags.joined()
            case arguments.contains("worktree"): worktrees
            case arguments.contains("stash"): stashes
            case arguments.contains("--format=%H%x00%aN%x00%aE%x00%at"): contributors
            case arguments.contains("--root") && arguments.contains("--name-status"): "A\0Notes/tab bar.md\0"
            case arguments.contains("--root") && arguments.contains("--numstat"): "2\t0\tNotes/tab bar.md\0"
            case arguments.contains("--root"):
                "diff --git a/Notes/tab bar.md b/Notes/tab bar.md\nnew file mode 100644\n--- /dev/null\n+++ b/Notes/tab bar.md\t\n@@ -0,0 +1,2 @@\n+# Tab bar\n+Six tabs fit at 720 points.\n"
            case arguments.contains("--name-status"): "M\0Sources/AppUI/RepositoryTabViews.swift\0"
            case arguments.contains("--numstat"): "2\t1\tSources/AppUI/RepositoryTabViews.swift\0"
            case arguments.contains("-p"):
                "diff --git a/Sources/AppUI/RepositoryTabViews.swift b/Sources/AppUI/RepositoryTabViews.swift\n--- a/Sources/AppUI/RepositoryTabViews.swift\n"
                    + "+++ b/Sources/AppUI/RepositoryTabViews.swift\n@@ -10,3 +10,4 @@ struct RepositoryTabBar: View {\n         Picker(\"Show\", selection: tab) {\n"
                    + "-            ForEach(RepositoryTab.allCases) { tab in\n+            ForEach(RepositoryTab.allCases) { tab in\n+                // Denser: six tabs fit.\n"
                    + "             }\n"
            default: ""
            }
            return .exited(0, stdout: output)
        }
    }

    /// M8 step 5: release notes for a range, as the sheet shows them before they're copied.
    @Test func releaseNotesRenderInLightAndDark() async throws {
        let records = [
            ("1", "", "feat: repository tabs for branches, tags and worktrees (M8 step 3a) (#118)", ""),
            ("2", "", "fix: a long comparison summary scrolls in its box (#118)", ""),
            ("3", " p", "Merge pull request #42 from octo/feat/search", "feat(search): find commits by author"),
            ("4", "", "docs: record M8 step 4, branch clean-up (#122)", ""),
            ("5", "", "Update the README", ""),
        ].map { id, merge, subject, body in "\u{1E}\(String(repeating: id, count: 64))\0\(String(repeating: "a", count: 64))\(merge)\0Ada\0\(subject)\0\(body)\n" }.joined()
        let runner = FakeCommandRunner { command in
            if command.arguments.contains("--first-parent") {
                return .exited(0, stdout: records)
            }
            if command.arguments.contains("for-each-ref") {
                return .exited(0, stdout: "refs/tags/v0.6.0\0 \nrefs/tags/v0.5.0\0 \n")
            }
            return .exited(0)
        }
        let store = CompareStore(repository: Self.info.repository, git: Git(runner: runner), base: Ref(kind: .tag, name: "v0.5.0"), head: Ref(kind: .tag, name: "v0.6.0"))
        await store.load()
        let gitHub = GitHubRepository(host: "github.com", owner: "octo", name: "another-git-ui")
        let notes = try await store.releaseNotes(gitHub: gitHub)
        #expect(notes.entries.count == 5)

        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = ReleaseNotesSheet(store: store, gitHub: gitHub, notes: notes) {}
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let file = try Snapshot.writeHosted(view, width: 680, appearance: appearance, name: "release-notes-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: file.path))
        }
    }

    /// M8 step 4: branch clean-up's sheet, listing what can go and what's kept with why, then after deleting.
    @Test func branchCleanupRendersInLightAndDark() async throws {
        let id: @Sendable (String) -> String = { String(repeating: $0, count: 64) }
        let now = Int(Date.now.timeIntervalSince1970)
        let infos = [
            "refs/heads/main\0*\0origin/main\0\0/Users/octo/another-git-ui\0\(id("0"))\0\(now)\0Ada\0Main",
            "refs/heads/feat/repository-tabs\0 \0origin/feat/repository-tabs\0gone\0\0\(id("1"))\0\(now - 3_600)\0Ada\0Tabs",
            "refs/heads/feat/stashes-contributors\0 \0origin/feat/stashes-contributors\0gone\0\0\(id("2"))\0\(now - 7_200)\0Ada\0Stashes",
            "refs/heads/fix/blame\0 \0origin/fix/blame\0gone\0\0\(id("3"))\0\(now - 86_400)\0Ada\0Blame",
            "refs/heads/spike\0 \0origin/spike\0gone\0/Users/octo/another-git-ui-spike\0\(id("4"))\0\(now - 86_400 * 3)\0Ada\0Spike",
        ].map { $0 + "\n" }.joined()
        let runner = FakeCommandRunner { command in
            let arguments = command.arguments
            if arguments.contains(where: { $0.contains("%(authorname)") }) { return .exited(0, stdout: infos) }
            if arguments.contains("--verify") { return .exited(0, stdout: String((arguments.last ?? "").prefix(64)) + "\n") }
            if arguments.contains("--is-ancestor") { return .exited(arguments.contains(id("3")) ? 1 : 0) }
            return .exited(0)
        }
        let url = { (number: Int) in URL(string: "https://github.com/octo/another-git-ui/pull/\(number)")! }
        let pullRequests: [String: BranchPullRequest] = [
            "feat/repository-tabs": BranchPullRequest(number: 118, title: "feat: repository tabs for branches, tags and worktrees", url: url(118), state: .merged, head: id("1")),
            "feat/stashes-contributors": BranchPullRequest(number: 119, title: "feat: Stashes and Contributors tabs", url: url(119), state: .merged, head: id("2")),
            "fix/blame": BranchPullRequest(number: 96, title: "fix: blame a renamed file", url: url(96), state: .merged, head: id("9")),
            "spike": BranchPullRequest(number: 31, title: "Treemap", url: url(31), state: .closed, head: id("4")),
        ]
        let store = BranchCleanupStore(repository: Self.info.repository, git: Git(runner: runner), gitHub: GitHubRepository(host: "github.com", owner: "octo", name: "another-git-ui"),
                                       lookUp: { _, names in BranchPullRequests(defaultBranch: "main", branches: pullRequests.filter { names.contains($0.key) }.mapValues { .init(isOnGitHub: false, pullRequest: $0) }) },
                                       gitHubName: { $0 })
        await store.load()
        #expect(store.toDelete.map(\.name) == ["feat/repository-tabs", "feat/stashes-contributors"])

        for stage in ["ready", "done"] {
            if stage == "done" {
                await store.delete()
            }
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let view = BranchCleanupSheet(store: store) {}
                    .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                let file = try Snapshot.writeHosted(view, width: 620, appearance: appearance, name: "branch-cleanup-\(stage)-\(suffix)")
                #expect(FileManager.default.fileExists(atPath: file.path))
            }
        }
    }

    /// M8 step 7: a year of HEAD's commits, a row per person, each dot sized by its change.
    @Test func timelineRendersInLightAndDark() throws {
        let people = [("Ada", "ada@example.com", 14), ("Linus", "linus@example.com", 9), ("Grace", "grace@example.com", 6), ("Bo", "bo@example.com", 2)]
        var commits: [TimelineCommit] = []
        for (index, person) in people.enumerated() {
            for number in 0..<person.2 {
                let day = Double((number * 37 + index * 11) % 365)
                let lines = [3, 12, 40, 150, 800, 2][(number + index) % 6]
                commits.append(TimelineCommit(id: "\(index)-\(number)", authorName: person.0, authorEmail: person.1, date: Date(timeIntervalSince1970: 1_733_000_000 + day * 86_400),
                                              subject: "Change \(number)", size: ChangeSize(added: lines, deleted: lines / 3, files: 1)))
            }
        }
        commits.sort { $0.date > $1.date }
        #expect(TimelineSection.caption(commits, whose: "HEAD's", isTruncated: true).hasPrefix("HEAD's newest 31 commits, "))
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = TimelineSection(commits: commits, caption: TimelineSection.caption(commits, whose: "HEAD's", isTruncated: false),
                                       hint: "A dot's size is how many lines its commit changed. Click one to show it in History.") { _ in }
                .frame(height: 300)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let file = try Snapshot.writeHosted(view, width: 900, appearance: appearance, name: "timeline-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: file.path))
        }
    }

    /// M8 step 7: with the Timeline, the tabs are wider than the narrowest column, so there they become a menu rather
    /// than make the window wider; with room, they're segments.
    @Test func theTabsNeverWidenTheWindow() {
        let store = RepositoryStore(repository: Self.info.repository, git: Git(runner: FakeCommandRunner { _ in .exited(0) }))
        let bar = NSHostingController(rootView: RepositoryTabBar(store: store))
        #expect(bar.sizeThatFits(in: .zero).width < 300)
        #expect(bar.sizeThatFits(in: CGSize(width: 2_000, height: 100)).width > 600)
    }

    /// M8 step 3: a stash's changes, then the untracked files it holds under a heading of their own.
    @Test func stashDetailRendersInLightAndDark() async throws {
        let store = RepositoryStore(repository: Self.info.repository, git: Git(runner: Self.tabsRunner(now: Int(Date.now.timeIntervalSince1970))))
        await store.load()
        store.tab = .stashes
        await store.loadTab()
        let stash = try #require(store.stashList?.last)
        let detail = store.stashStore(for: stash)
        await detail.load()
        #expect(detail.changes?.files.map(\.path) == ["Sources/AppUI/RepositoryTabViews.swift"])
        #expect(detail.changes?.untracked.map(\.path) == ["Notes/tab bar.md"])

        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let view = StashDetailView(store: detail, stash: stash)
                .frame(height: 560)
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            let file = try Snapshot.writeHosted(view, width: 720, appearance: appearance, name: "stash-detail-\(suffix)")
            #expect(FileManager.default.fileExists(atPath: file.path))
        }
    }

    /// M8 step 3: the tab bar over the Branches, Tags and Worktrees tabs, with pull requests and releases looked up.
    @Test func repositoryTabsRenderInLightAndDark() async throws {
        let url = { (number: Int) in URL(string: "https://github.com/octo/another-git-ui/pull/\(number)")! }
        let pullRequests: [String: BranchPullRequests.Branch] = [
            "feat/tabs": .init(isOnGitHub: true, pullRequest: BranchPullRequest(number: 42, title: "Repository tabs", url: url(42), state: .open, base: "main")),
            "feat/releases": .init(isOnGitHub: true, pullRequest: BranchPullRequest(number: 44, title: "Release notes", url: url(44), state: .draft, base: "main")),
            "spike": .init(isOnGitHub: true, pullRequest: BranchPullRequest(number: 31, title: "Treemap", url: url(31), state: .closed, base: "main")),
        ]
        let release = { (tag: String) in URL(string: "https://github.com/octo/another-git-ui/releases/tag/\(tag)")! }
        let releases = [
            "v0.6.0-rc.1": ReleaseSummary(name: "0.6.0-rc.1", url: release("v0.6.0-rc.1"), isPrerelease: true),
            "v0.5.0": ReleaseSummary(name: "0.5.0", url: release("v0.5.0"), isLatest: true),
            "v0.4.0": ReleaseSummary(name: "0.4.0", url: release("v0.4.0")),
        ]
        let store = RepositoryStore(
            repository: Self.info.repository, git: Git(runner: Self.tabsRunner(now: Int(Date.now.timeIntervalSince1970))),
            lookUpBranchPullRequests: { _, names in BranchPullRequests(defaultBranch: "main", branches: pullRequests.filter { names.contains($0.key) }) },
            lookUpReleases: { _, tags in releases.filter { tags.contains($0.key) } },
            worktreeRoot: URL(fileURLWithPath: "/Users/octo/Library/Application Support/AnotherGitUI/Worktrees")
        )
        await store.load()
        for tab in [RepositoryTab.branches, .tags, .stashes, .worktrees, .contributors] {
            store.tab = tab
            await store.loadTab()
        }
        let infos = try #require(store.branchInfos)
        infos.forEach { store.branchAppeared($0.ref) }
        try #require(store.tagList).forEach { store.tagAppeared($0.name) }
        for _ in 0..<200 where store.releases.count < 4 || store.pullRequest(of: Ref(kind: .remoteBranch, name: "origin/feat/releases")) == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(BranchesTabView.sections(infos, hiding: store.branches).map { $0.items.map(\.ref.name) } == [
            ["main", "feat/tabs", "fix/blame", "spike"], ["origin/feat/releases"],
        ])
        #expect(store.compareBase(of: Ref(kind: .branch, name: "feat/tabs")) == nil)

        #expect(store.contributorList?.map(\.commits) == [214, 87, 9])
        for tab in [RepositoryTab.branches, .tags, .stashes, .worktrees, .contributors] {
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                store.tab = tab
                let view = VStack(alignment: .leading, spacing: 0) {
                    RepositoryTabBar(store: store)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                    Rectangle().fill(Theme.border).frame(height: 1)
                    Group {
                        switch tab {
                        case .branches: BranchesTabView(store: store, showInGraph: { _ in }, compare: { _, _ in }, openPullRequest: { _ in })
                        case .tags: TagsTabView(store: store) { _ in }
                        case .stashes: StashesTabView(store: store) { _ in }
                        case .contributors: ContributorsTabView(store: store)
                        default: WorktreesTabView(store: store) { _ in }
                        }
                    }
                    .frame(height: 330)
                }
                .background(Theme.canvas)
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
                let file = try Snapshot.writeHosted(view, width: tab == .stashes ? 1_040 : 720, appearance: appearance, name: "repository-tab-\(tab.rawValue)-\(suffix)")
                #expect(FileManager.default.fileExists(atPath: file.path))
            }
        }
    }
}

/// A Mac with Apple Intelligence, for the field's button.
private struct SnapshotAsker: SearchAsker {
    func parts(for question: String, today: Date) async throws -> SearchParts {
        SearchParts()
    }
}

/// The field owns its focus, which only a view can hold.
private struct SearchSnapshotHost: View {
    let search: HistorySearchStore
    @State var selection: Commit.ID?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HistorySearchField(store: search, isFocused: $isFocused)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)
            HistorySearchResults(search: search, selection: $selection, showInGraph: { _ in })
        }
    }
}
