import AppState
import GitEngine
import GitHubAPI
import SwiftUI

/// A linked repository: what it is, its history as a graph a page at a time, and the selected commit beside it.
struct RepositoryView: View {
    let store: RepositoryStore
    /// Which account the repository's GitHub lookups use (CR-03).
    var account: RepositoryAccountChip?
    /// Opens one of the repository's pull requests in the app (CR-13).
    var openPullRequest: ((Int) async -> LinkOutcome)?
    @State private var selection: HistoryRow.ID?
    /// The last of the store's jumps the graph has moved to (M7).
    @State private var handledJump = 0
    /// A history or a blame, opened from a diff's context menu, in place of the graph.
    @State private var destination: RepositoryDestination?
    @FocusState private var isHistoryFocused: Bool
    /// The search's selected commit (M8), apart from the graph's, so clearing the search goes back to where the graph was.
    @State private var searchSelection: Commit.ID?
    @FocusState private var isSearchFocused: Bool
    @AppStorage(SettingsKey.editor) private var editorID = ""
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RepositoryHeader(repository: store.repository, info: store.info, isLoading: store.isLoading, account: account,
                             branches: store.branches, isSwitching: store.isSwitching, switchTo: switchTo,
                             pullRequest: store.headPullRequest, openPullRequest: open, headTracking: store.headTracking,
                             jump: isGraphShown ? jumpControl : nil, jumpLoading: store.jumpLoading,
                             focus: isGraphShown ? GraphFocusMenu(scope: store.scope, focus: focus) : nil) {
                destination = .compare(base: nil, head: nil)
            }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 12)
            RepositoryNotices(store: store)
            if destination == nil, store.info != nil {
                RepositoryTabBar(store: store)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }
            Rectangle().fill(Theme.border).frame(height: 1)
            switch destination {
            case .history(let scope):
                ScopedHistoryView(store: store.historyStore(for: scope), repository: store, onOpen: { destination = $0 }) {
                    destination = nil
                }
                .id(destination)
            case .blame(let path, let revision, let line):
                BlameView(store: store.blameStore(path: path, revision: revision), line: line) {
                    destination = nil
                }
                .id(destination)
            case .compare(let base, let head):
                CompareView(store: store.compareStore(base: base, head: head), repository: store, onOpen: { destination = $0 }) {
                    destination = nil
                }
                .id(destination)
            case nil where store.tab == .branches:
                BranchesTabView(store: store, showInGraph: showInGraph(branch:), compare: { destination = .compare(base: $1, head: $0) },
                                openPullRequest: { open(.pullRequest($0)) })
            case nil where store.tab == .tags:
                TagsTabView(store: store) { go(to: .revision($0.commit)) }
            case nil where store.tab == .stashes:
                StashesTabView(store: store) { stash in
                    if let base = stash.parents.first {
                        go(to: .revision(base))
                    }
                }
            case nil where store.tab == .worktrees:
                WorktreesTabView(store: store) { go(to: .revision($0.head)) }
            case nil where store.tab == .contributors:
                ContributorsTabView(store: store)
            case nil where store.tab == .timeline:
                TimelineTabView(store: store) { go(to: .revision($0.id)) }
            case nil:
                FocusSplit(screen: .repository, idealListWidth: 520) {
                    history
                } detail: {
                    if store.search.query != nil {
                        if let commit = store.search.results.first(where: { $0.id == searchSelection }) {
                            CommitDetailView(store: store.commitStore(for: commit), gitHub: store.info?.gitHub) { destination = $0 }
                                .id(commit)
                        }
                    } else if selection == WorkingRow.id, let working = store.working {
                        WorkingChangesView(store: store.workingChangesStore(), status: working.status, revision: store.workingRevision)
                            // After a switch the changes are on another branch, which the header names.
                            .id(String(describing: store.info?.head))
                    } else if let row = store.rows.first(where: { $0.id == selection }) {
                        CommitDetailView(store: store.commitStore(for: row.commit), gitHub: store.info?.gitHub) { destination = $0 }
                            // The whole commit, refs too: after a switch or a reload, its branches show where they are now.
                            .id(row.commit)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.canvas)
        .environment(\.autolinks, AutolinkContext(store: store, linker: store.autolinker, openCommit: openCommit, openReference: open))
        .environment(\.editorOpener, editorOpener)
        .navigationTitle(store.repository.name)
        .alert(Self.title(store.switchProblem), isPresented: Binding(get: { store.switchProblem != nil }, set: { if !$0 { store.switchProblem = nil } }),
               presenting: store.switchProblem) { _ in
            Button("OK", role: .cancel) {}
        } message: { problem in
            Text(Self.message(problem))
        }
        .task {
            await store.appeared()
        }
        // A tab reads its list when first shown, and checks it again after each load (M8).
        .task(id: "\(store.tab.rawValue)|\(store.reloads)") {
            await store.loadTab()
        }
        .onDisappear {
            store.disappeared()
        }
        // Like a mail list: the newest commit is selected, so the detail pane starts with something in it.
        .onChange(of: store.rows.first?.id, initial: true) { _, first in
            if selection == nil || (selection != WorkingRow.id && !store.rows.contains(where: { $0.id == selection })) {
                selection = first
            }
        }
        // Once the working changes are committed, stashed or undone, HEAD's commit takes their place (M7).
        .onChange(of: store.working == nil) { _, isGone in
            if isGone, selection == WorkingRow.id {
                selection = store.rows.first { $0.commit.refs.contains(where: \.isHead) }?.id ?? store.rows.first?.id
            }
        }
        // A search's newest match is selected as it comes in, unless one that's still listed already is (M8). The
        // search outlives this view, so its results can be there when the view is made again.
        .onChange(of: store.search.results.first?.id, initial: true) { _, first in
            if !store.search.results.contains(where: { $0.id == searchSelection }) {
                searchSelection = first
            }
        }
        .focusedSceneValue(\.searchHistory, searchHistoryAction)
        // What ⌘K or an editor's link chose here (M8), once, even when this view was made again after the choice, and
        // once the repository is read.
        .onChange(of: store.paletteRequest, initial: true) { takePaletteRequest() }
        .onChange(of: store.info == nil) { takePaletteRequest() }
    }

    /// Opens this checkout's files in the chosen editor (M8); a bare repository has no files to open.
    private var editorOpener: EditorOpener? {
        guard !store.repository.isBare, let editor = Editor.chosen(editorID) else { return nil }
        return EditorOpener(root: store.repository.path, editor: editor)
    }

    private func takePaletteRequest() {
        if let target = store.takePaletteRequest() {
            perform(target)
        }
    }

    /// Edit ▸ Search History… (⌘F), from any tab.
    private var searchHistoryAction: SearchHistoryAction? {
        guard store.info != nil, !store.rows.isEmpty else { return nil }
        return SearchHistoryAction(repository: store.repository.path, focus: focusSearch)
    }

    /// The History tab, with the keyboard in its search field, once the field is on screen.
    private func focusSearch() {
        destination = nil
        store.tab = .history
        Task { isSearchFocused = true }
    }

    @ViewBuilder private var history: some View {
        if let error = store.error, store.rows.isEmpty {
            ProblemNote(message: error, command: nil)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if store.info == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.rows.isEmpty {
            Text("No commits yet")
                .font(Theme.heading(18))
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                HistorySearchField(store: store.search, isFocused: $isSearchFocused)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                if store.search.query != nil {
                    HistorySearchResults(search: store.search, selection: $searchSelection, showInGraph: showInGraph)
                } else {
                    graph
                }
            }
        }
    }

    /// Rows of one fixed height, with no gaps between them, so the graph's lines join up from row to row.
    private var graph: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let columns = max(store.graphColumns, store.working?.graph.width ?? 1)
                    ForEach(store.rows) { row in
                        let working = store.working?.headID == row.id ? store.working : nil
                        if working != nil {
                            LiveWorkingRow(store: store, headID: row.id, isSelected: selection == WorkingRow.id)
                                .id(WorkingRow.id)
                                .contentShape(.rect)
                                .onTapGesture {
                                    selection = WorkingRow.id
                                    isHistoryFocused = true
                                }
                        }
                        HistoryRowView(row: row, columns: columns, isSelected: row.id == selection, tracking: store.tracking,
                                       mark: store.mark(of: row.id), size: store.changeSizes[row.id], workingLine: working?.graph.lane)
                            .id(row.id)
                            .contentShape(.rect)
                            .onTapGesture {
                                selection = row.id
                                isHistoryFocused = true
                            }
                            .onAppear {
                                store.rowAppeared(row.id)
                                if row.id == store.rows.last?.id {
                                    Task { await store.loadMore() }
                                }
                            }
                            .onDisappear {
                                store.rowDisappeared(row.id)
                            }
                    }
                }
                .padding(.vertical, 8)
            }
            .focusable()
            .focused($isHistoryFocused)
            .focusEffectDisabled()
            .onKeyPress(.downArrow) { move(1, proxy) }
            .onKeyPress(.upArrow) { move(-1, proxy) }
            .modifier(ReopensDetail())
            // Back from being put away (CR-10) or from a history, the graph opens at the selected commit.
            .onAppear {
                if let selection {
                    proxy.scrollTo(selection)
                }
            }
            // HEAD at the first load, then each jump (M7); one already shown doesn't move the selection again.
            .onChange(of: store.jump, initial: true) { _, jump in
                guard let jump, jump.serial > handledJump, store.rows.contains(where: { $0.id == jump.commitID }) else { return }
                handledJump = jump.serial
                selection = jump.commitID
                proxy.scrollTo(jump.commitID, anchor: .center)
                if jump.byUser {
                    isHistoryFocused = true
                }
            }
            .environment(\.branchPullRequestMenu, BranchPullRequestMenu(statuses: store.refPullRequests, open: open))
            .environment(\.graphFocusMenu, GraphFocusMenu(scope: store.scope, focus: focus))
        }
    }

    /// A search shown meanwhile runs again over what the graph now shows (M8).
    private func focus(_ scope: GraphScope) {
        Task {
            await store.focus(scope)
            store.search.rerun()
        }
    }

    /// A commit ID in a message (M7): back to the graph, with the commit selected.
    private func openCommit(_ id: String) {
        go(to: .revision(id))
    }

    /// Back to the graph, at the target. Only the graph shows a jump, so a search shown instead closes (M8).
    private func go(to target: JumpTarget) {
        destination = nil
        store.tab = .history
        closeSearch()
        Task { await store.jump(to: target) }
    }

    /// A branch from the Branches tab: the graph, focused on it (M8).
    private func showInGraph(branch ref: Ref) {
        store.tab = .history
        closeSearch()
        focus(.branch(Ref(kind: ref.kind, name: ref.name)))
    }

    /// The graph is on screen: Jump… and Focus act on it.
    private var isGraphShown: Bool {
        destination == nil && store.tab == .history
    }

    /// What ⌘K chose in this repository (M8).
    private func perform(_ target: RepositoryPaletteTarget) {
        switch target {
        case .branch(let ref): go(to: .revision(ref.fullName))
        case .tag(_, let commit): go(to: .revision(commit))
        case .commit(let id): go(to: .revision(id))
        case .jumpToHead: go(to: .head)
        case .file(let path): destination = .history(.file(path: path, revision: "HEAD"))
        case .blame(let path, let line): destination = .blame(path: path, revision: "HEAD", line: line)
        case .lineHistory(let path, let line): destination = .history(.lines(path: path, lines: line...line, revision: "HEAD"))
        case .searchHistory:
            focusSearch()
        }
    }

    /// Closes a shown search, keeping what's typed but not run while the graph shows.
    private func closeSearch() {
        if store.search.query != nil {
            store.search.clear()
        }
    }

    /// A search result in its place in the graph (M8): the search closes, and the graph loads down to the commit.
    private func showInGraph(_ id: Commit.ID) {
        store.search.clear()
        Task { await store.jump(to: .revision(id)) }
    }

    /// A number in a message (M7): one of the repository's pull requests opens in the app; an issue, or anything the app
    /// can't open, opens on GitHub.
    private func open(_ reference: IssueReference) {
        guard let gitHub = store.info?.gitHub else { return }
        let lookup = store.references[reference]
        let page = if case .found(let summary)? = lookup { summary.url } else {
            URL(string: "https://\(gitHub.host)/\(reference.owner)/\(reference.name)/issues/\(reference.number)")
        }
        let isIssue = if case .found(let summary)? = lookup { summary.kind == .issue } else { false }
        Task {
            if reference.isIn(gitHub), !isIssue, await openPullRequest?(reference.number) == .opened {
                return
            }
            if let page {
                openURL(page)
            }
        }
    }

    private var jumpControl: JumpControl {
        JumpControl(defaultBranch: store.defaultBranchName, problem: store.jumpProblem, serial: store.jump?.serial ?? 0) { target in
            go(to: target)
        }
    }

    private func switchTo(_ ref: Ref) {
        Task { await store.switchBranch(to: ref) }
    }

    /// Opens a branch's pull request in the app, else on GitHub if the app can't; Create opens GitHub's page (CR-13).
    private func open(_ status: BranchPullRequestStatus) {
        switch status {
        case .pullRequest(let pullRequest):
            Task {
                if await openPullRequest?(pullRequest.number) != .opened {
                    openURL(pullRequest.url)
                }
            }
        case .create(let url):
            openURL(url)
        case .notOnGitHub:
            break
        }
    }

    static func title(_ problem: BranchSwitchProblem?) -> Text {
        switch problem {
        case .uncommittedChanges: Text("Commit or stash your changes first")
        case .failed(let branch, _): Text("Couldn't switch to \(branch)")
        case nil: Text("")
        }
    }

    static func message(_ problem: BranchSwitchProblem) -> String {
        switch problem {
        case .uncommittedChanges(let branch):
            "Tracked files have changes that aren't committed, so Another Git UI didn't switch to \(branch) and changed nothing. Commit them, or set them aside with git stash, then switch again."
        case .failed(_, let message):
            message
        }
    }

    /// ↑ and ↓ move the selection, the working changes included, scrolling it into view and loading the next page
    /// near the end.
    private func move(_ offset: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard let next = store.neighbour(of: selection, by: offset) else { return .ignored }
        selection = next
        proxy.scrollTo(next)
        if store.rows.suffix(20).contains(where: { $0.id == next }) {
            Task { await store.loadMore() }
        }
        return .handled
    }
}

/// The working changes' row, reading the store's `working` in its own `body`, so the counts it shows are the store's now.
/// Handed `working` by the lazy list's closure, a row built while the graph reloaded kept the counts it was built with,
/// and never heard of the fresh ones (BF-22).
private struct LiveWorkingRow: View {
    let store: RepositoryStore
    let headID: String
    let isSelected: Bool

    var body: some View {
        if let working = store.working, working.headID == headID {
            WorkingChangesRowView(working: working, columns: max(store.graphColumns, working.graph.width), isSelected: isSelected)
        }
    }
}

struct HistoryRowView: View {
    let row: HistoryRow
    let columns: Int
    var isSelected = false
    /// Each local branch's upstream and ahead/behind, for the row's branch pills (M7).
    var tracking: [String: BranchTracking] = [:]
    var mark: RowMark?
    var size: ChangeSize?
    /// HEAD's row under the working changes: the column their line comes down by (M7).
    var workingLine: Int?
    @Environment(\.branchPullRequestMenu) private var menu
    @Environment(\.graphFocusMenu) private var focusMenu
    @Environment(\.autolinks) private var autolinks

    var body: some View {
        HStack(spacing: 10) {
            GraphCell(row: row.graph, columns: columns, isMerge: row.commit.parents.count > 1, isHead: row.commit.refs.contains(where: \.isHead),
                      workingLine: workingLine)
            CommitRow(commit: row.commit, tracking: tracking, mark: mark, size: size)
        }
        .padding(.horizontal, 16)
        .frame(height: GraphCell.rowHeight, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Theme.accent.opacity(0.12) : .clear)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        // The pull requests of the branches on this commit (CR-13), and focusing on them (M7): one menu for the row,
        // which is one VoiceOver element, so its items are the row's actions too.
        .modifier(RowMenu(items: menuItems))
    }

    private var menuItems: [RowMenuItem] {
        var items: [RowMenuItem] = []
        if let menu {
            items += menu.actions(for: row.commit.refs).map { item in RowMenuItem(title: item.title) { menu.open(item.status) } }
        }
        if let focusMenu {
            items += focusMenu.items(for: row.commit.refs)
        }
        if let autolinks {
            items += autolinks.menuItems(for: row.commit.subject)
        }
        return items
    }
}

/// The graph's "Working changes" row (M7): what isn't committed yet, counted, right above HEAD's commit.
struct WorkingChangesRowView: View {
    let working: WorkingRow
    let columns: Int
    var isSelected = false

    var body: some View {
        HStack(spacing: 10) {
            GraphCell(row: working.graph, columns: columns, isWorking: true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Working changes")
                    .foregroundStyle(Theme.text)
                Text(Self.counts(working.status).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            .lineLimit(1)
            .padding(.vertical, 3)
        }
        .padding(.horizontal, 16)
        .frame(height: GraphCell.rowHeight, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Theme.accent.opacity(0.12) : .clear)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Working changes: \(Self.counts(working.status).joined(separator: ", "))")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// "1 in conflict", "2 staged", "1 not staged", "3 untracked", leaving out what there's none of.
    nonisolated static func counts(_ status: WorkingStatus) -> [String] {
        [(status.conflicted, "in conflict"), (status.staged, "staged"), (status.unstaged, "not staged"), (status.untracked, "untracked")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)" }
    }
}

struct RowMenuItem {
    let title: String
    let action: @MainActor () -> Void
}

struct RowMenu: ViewModifier {
    let items: [RowMenuItem]

    func body(content: Content) -> some View {
        if items.isEmpty {
            content
        } else {
            content
                .contextMenu {
                    ForEach(items, id: \.title) { item in
                        Button(item.title, action: item.action)
                    }
                }
                .accessibilityActions {
                    ForEach(items, id: \.title) { item in
                        Button(item.title, action: item.action)
                    }
                }
        }
    }
}

/// What the graph is focused on, and how to change it (M7), for the header's Focus menu and each row's menu.
struct GraphFocusMenu: Equatable {
    let scope: GraphScope
    let focus: @MainActor (GraphScope) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.scope == rhs.scope
    }

    /// "Focus on <branch>" for each branch and remote branch on a row, unless it's the focus already, and "Show All
    /// Branches" while focused.
    func items(for refs: [Ref]) -> [RowMenuItem] {
        var items = refs.compactMap { ref -> RowMenuItem? in
            guard ref.kind == .branch || ref.kind == .remoteBranch else { return nil }
            let target = GraphScope.branch(Ref(kind: ref.kind, name: ref.name))
            guard target != scope else { return nil }
            return RowMenuItem(title: "Focus on \(ref.name)") { focus(target) }
        }
        if scope != .all {
            items.append(RowMenuItem(title: "Show All Branches") { focus(.all) })
        }
        return items
    }

    /// The menu's label: "All Branches", the checked-out branch's name, or the focused branch's.
    func title(head: RepositoryInfo.Head?) -> String {
        switch scope {
        case .all: "All Branches"
        case .head: head.map(FocusMenuButton.headName) ?? "Current Branch"
        case .branch(let ref): ref.name
        }
    }
}

extension EnvironmentValues {
    @Entry var graphFocusMenu: GraphFocusMenu?
}

/// The header's Focus menu (M7): every branch, the checked-out branch with its upstream, or one branch.
struct FocusMenuButton: View {
    let menu: GraphFocusMenu
    let head: RepositoryInfo.Head
    let branches: BranchList?

    var body: some View {
        // Neutral while every branch shows, filled in the accent color while a focus filters the graph.
        if menu.scope == .all {
            picker.buttonStyle(.glass)
        } else {
            picker.buttonStyle(.glassProminent)
        }
    }

    private var picker: some View {
        Menu {
            choice("All Branches", .all)
            choice(head.isUnborn ? "Current Branch" : "Current Branch (\(Self.headName(head)))", .head)
                .disabled(head.isUnborn)
            if let branches {
                Divider()
                ForEach(branches.local.prefix(BranchMenu.shownCount), id: \.self) { ref in
                    choice(ref.name, .branch(Ref(kind: .branch, name: ref.name)))
                }
                if !branches.remote.isEmpty {
                    Menu("Remote Branches") {
                        ForEach(branches.remote.prefix(BranchMenu.shownCount), id: \.self) { ref in
                            choice(ref.name, .branch(Ref(kind: .remoteBranch, name: ref.name)))
                        }
                    }
                }
            }
        } label: {
            Label(menu.title(head: head), systemImage: menu.scope == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .menuStyle(.button)
        .fixedSize()
        .help("Show every branch, or focus on one branch and its upstream")
        .accessibilityLabel("Focus: \(menu.title(head: head))")
    }

    private func choice(_ title: String, _ scope: GraphScope) -> some View {
        Toggle(title, isOn: Binding(get: { menu.scope == scope }, set: { _ in menu.focus(scope) }))
    }

    nonisolated static func headName(_ head: RepositoryInfo.Head) -> String {
        switch head {
        case .branch(let name), .unborn(let name): name
        case .detached(let id): "HEAD at \(id.prefix(7))"
        }
    }
}

extension RepositoryInfo.Head {
    var isUnborn: Bool {
        if case .unborn = self { return true }
        return false
    }
}

/// One row of the commit graph: lines from the children above, the commit's dot, and lines down to its parents.
/// Lines take their lane's color; the overflow column, shared by every lane past the limit, is dashed and muted.
struct GraphCell: View {
    // Read by the Canvas renderer, which doesn't run on the main actor.
    nonisolated static let rowHeight: CGFloat = 44
    nonisolated static let laneWidth: CGFloat = 14
    /// Room on each side of the lanes for the HEAD ring, which reaches 7.7 pt from a node's centre where a lane gives
    /// 7 pt (BF-07).
    nonisolated static let margin: CGFloat = 1
    nonisolated static let palette = [Theme.accent, Theme.info, Theme.success, Theme.warning, Theme.danger, Theme.syntaxFunction]

    let row: GraphRow
    let columns: Int
    var isMerge = false
    var isHead = false
    /// The working changes' row (M7): a hollow, dashed dot whose dashed line runs down into HEAD's.
    var isWorking = false
    /// HEAD's row under the working changes: the column their dashed line comes down by.
    var workingLine: Int?

    var body: some View {
        Canvas { context, size in
            let middle = size.height / 2
            let radius: CGFloat = 4
            let ringRadius = radius + 3
            func x(_ column: Int) -> CGFloat {
                Self.margin + Self.laneWidth * (CGFloat(column) + 0.5)
            }
            func stroke(_ column: Int, dashed: Bool = false, _ build: (inout Path) -> Void) {
                var path = Path()
                build(&path)
                let dash: [CGFloat] = dashed ? [3, 3] : column >= GraphLayout.defaultMaxLanes ? [2, 3] : []
                context.stroke(path, with: .color(Self.color(column)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: dash))
            }
            for column in row.passing {
                stroke(column) { path in
                    path.move(to: CGPoint(x: x(column), y: 0))
                    path.addLine(to: CGPoint(x: x(column), y: size.height))
                }
            }
            for column in row.incoming {
                stroke(column) { path in
                    path.move(to: CGPoint(x: x(column), y: 0))
                    path.addCurve(to: CGPoint(x: x(row.lane), y: middle), control1: CGPoint(x: x(column), y: middle * 0.6), control2: CGPoint(x: x(row.lane), y: middle * 0.4))
                }
            }
            for column in row.outgoing {
                stroke(column, dashed: isWorking) { path in
                    path.move(to: CGPoint(x: x(row.lane), y: middle))
                    path.addCurve(to: CGPoint(x: x(column), y: size.height), control1: CGPoint(x: x(row.lane), y: middle * 1.6), control2: CGPoint(x: x(column), y: middle * 1.4))
                }
            }
            if let workingLine {
                stroke(workingLine, dashed: true) { path in
                    path.move(to: CGPoint(x: x(workingLine), y: 0))
                    path.addCurve(to: CGPoint(x: x(row.lane), y: middle), control1: CGPoint(x: x(workingLine), y: middle * 0.6), control2: CGPoint(x: x(row.lane), y: middle * 0.4))
                }
            }
            let dot = Path(ellipseIn: CGRect(x: x(row.lane) - radius, y: middle - radius, width: radius * 2, height: radius * 2))
            if isWorking {
                context.fill(dot, with: .color(Theme.canvas))
                context.stroke(dot, with: .color(Self.color(row.lane)), style: StrokeStyle(lineWidth: 1.6, dash: [2, 2]))
            } else if isMerge {
                context.fill(dot, with: .color(Theme.canvas))
                context.stroke(dot, with: .color(Self.color(row.lane)), lineWidth: 1.6)
            } else {
                context.fill(dot, with: .color(Self.color(row.lane)))
            }
            if isHead {
                let ring = Path(ellipseIn: CGRect(x: x(row.lane) - ringRadius, y: middle - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
                context.stroke(ring, with: .color(Theme.accentStrong), lineWidth: 1.4)
            }
        }
        .frame(width: Self.laneWidth * CGFloat(max(columns, 1)) + Self.margin * 2)
        .accessibilityHidden(true)
    }

    nonisolated static func color(_ column: Int) -> Color {
        column >= GraphLayout.defaultMaxLanes ? Theme.textTertiary : palette[column % palette.count]
    }
}

struct RepositoryHeader: View {
    let repository: Repository
    let info: RepositoryInfo?
    let isLoading: Bool
    var account: RepositoryAccountChip?
    /// The branches to switch to (CR-09); nil shows the branch without a menu.
    var branches: BranchList?
    var isSwitching = false
    var switchTo: ((Ref) -> Void)?
    /// The checked-out branch's pull request, or how to open one (CR-13).
    var pullRequest: BranchPullRequestStatus?
    var openPullRequest: ((BranchPullRequestStatus) -> Void)?
    /// The checked-out branch's upstream and ahead/behind (M7).
    var headTracking: BranchTracking?
    /// Nil hides "Jump…" (M7).
    var jump: JumpControl?
    /// How many commits a jump is loading, while it does.
    var jumpLoading: Int?
    /// Nil hides the Focus menu (M7).
    var focus: GraphFocusMenu?
    /// Nil hides "Compare…".
    var onCompare: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(repository.name)
                    .font(Theme.display(24))
                    .foregroundStyle(Theme.text)
                Spacer()
                if let jumpLoading {
                    Text("Loading \(jumpLoading.formatted()) commits…")
                        .font(.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
                if isLoading {
                    ProgressView().controlSize(.small)
                }
                if let jump, info != nil {
                    JumpButton(control: jump)
                }
                if let focus, let info {
                    FocusMenuButton(menu: focus, head: info.head, branches: branches)
                }
                if let onCompare, info != nil {
                    Button("Compare…", systemImage: "arrow.left.arrow.right", action: onCompare)
                        .buttonStyle(.glass)
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                        .help("Compare two branches, remote branches or tags (⇧⌘C)")
                }
            }
            Text(repository.path)
                .font(.caption.monospaced())
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            if let info {
                HStack(spacing: 6) {
                    BranchMenu(head: info.head, tracking: headTracking, branches: branches, isBusy: isLoading || isSwitching, switchTo: switchTo)
                    if let pullRequest {
                        BranchPullRequestChip(status: pullRequest, open: openPullRequest)
                    }
                    if let gitHub = info.gitHub {
                        Pill(gitHub.host == "github.com" ? gitHub.fullName : "\(gitHub.host)/\(gitHub.fullName)", systemImage: "link", color: Theme.info)
                    }
                    if let account {
                        account
                    }
                    if info.repository.isBare {
                        Pill("Bare", color: Theme.textTertiary)
                    }
                    if info.objectFormat != "sha1" {
                        Pill(info.objectFormat.uppercased(), color: Theme.textTertiary)
                    }
                }
            }
        }
    }
}

struct HeadPill: View {
    let head: RepositoryInfo.Head
    var tracking: BranchTracking?

    var body: some View {
        switch head {
        case .branch(let name):
            Pill(name, systemImage: "arrow.triangle.branch", color: Theme.accentStrong,
                 detail: TrackingLabel.detail(tracking), detailSystemImage: TrackingLabel.systemImage(tracking))
                .help(TrackingLabel.help(name, tracking))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(TrackingLabel.spoken("Branch \(name)", tracking))
        case .unborn(let name): Pill("\(name), no commits yet", systemImage: "arrow.triangle.branch", color: Theme.textTertiary)
        case .detached(let id): Pill("Detached at \(id.prefix(7))", systemImage: "scope", color: Theme.warning)
        }
    }
}

/// The checked-out branch. With branches to offer it's a menu that switches to another (CR-09): the local branches,
/// with a checkmark on the current one, then the remote branches that have no local branch yet. Each list shows the
/// most recently committed ones and says how many more there are.
struct BranchMenu: View {
    let head: RepositoryInfo.Head
    var tracking: BranchTracking?
    let branches: BranchList?
    var isBusy = false
    let switchTo: ((Ref) -> Void)?

    static let shownCount = 20

    var body: some View {
        if let branches, let switchTo, !branches.local.isEmpty || !branches.remote.isEmpty {
            Menu {
                ForEach(branches.local.prefix(Self.shownCount), id: \.self) { ref in
                    Toggle(ref.name, isOn: Binding(get: { ref.isHead }, set: { _ in
                        if !ref.isHead {
                            switchTo(ref)
                        }
                    }))
                }
                Self.more(branches.local.count)
                if !branches.remote.isEmpty {
                    Divider()
                    Menu("Remote Branches") {
                        ForEach(branches.remote.prefix(Self.shownCount), id: \.self) { ref in
                            Button(ref.name) { switchTo(ref) }
                        }
                        Self.more(branches.remote.count)
                    }
                }
            } label: {
                HeadPill(head: head, tracking: tracking)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(isBusy)
            .help("Switch to another branch")
        } else {
            HeadPill(head: head, tracking: tracking)
        }
    }

    /// A disabled item saying how many branches the menu leaves out.
    @ViewBuilder private static func more(_ count: Int) -> some View {
        let hidden = count - shownCount
        if hidden > 0 {
            Text(hidden == 1 ? "1 more branch" : "\(hidden) more branches")
        }
    }
}

/// The checked-out branch's pull request beside its name (CR-13): "#42 · Open" opens it in the app, Create Pull Request…
/// opens GitHub's page for one, and Not on GitHub says the branch has to be pushed first.
struct BranchPullRequestChip: View {
    let status: BranchPullRequestStatus
    let open: ((BranchPullRequestStatus) -> Void)?

    var body: some View {
        switch status {
        case .pullRequest(let pullRequest):
            Button { open?(status) } label: {
                Pill("#\(pullRequest.number) · \(Self.title(pullRequest.state))", systemImage: Self.systemImage(pullRequest.state), color: Self.color(pullRequest.state))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(Text(verbatim: "Open pull request #\(pullRequest.number), \(pullRequest.title)"))
            .accessibilityLabel(Text(verbatim: "Pull request #\(pullRequest.number), \(Self.title(pullRequest.state))"))
        case .create:
            Button { open?(status) } label: {
                Pill("Create Pull Request…", systemImage: "plus", color: Theme.success)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("This branch has no pull request. Open GitHub's page to create one.")
        case .notOnGitHub:
            Pill("Not on GitHub", systemImage: "icloud.slash", color: Theme.textTertiary)
                .fixedSize()
                .help("Push this branch to GitHub first; then a pull request can be opened from it.")
        }
    }

    nonisolated static func title(_ state: BranchPullRequest.State) -> String {
        switch state {
        case .open: "Open"
        case .draft: "Draft"
        case .merged: "Merged"
        case .closed: "Closed"
        }
    }

    /// The same icons and colours as the pull request page's state pill.
    static func systemImage(_ state: BranchPullRequest.State) -> String {
        switch state {
        case .open: "arrow.triangle.pull"
        case .draft: "pencil"
        case .merged: "arrow.triangle.merge"
        case .closed: "xmark"
        }
    }

    static func color(_ state: BranchPullRequest.State) -> Color {
        switch state {
        case .open: Theme.success
        case .draft: Theme.textTertiary
        case .merged: Theme.info
        case .closed: Theme.danger
        }
    }

    /// A commit row's context menu item and VoiceOver action, naming the branch for Create.
    nonisolated static func action(_ status: BranchPullRequestStatus, branch: String) -> String? {
        switch status {
        case .pullRequest(let pullRequest): "Open Pull Request #\(pullRequest.number)"
        case .create: "Create Pull Request for \(branch)…"
        case .notOnGitHub: nil
        }
    }
}

/// The graph's branches and their pull requests (CR-13). Equal when the statuses are, so a redraw of the screen
/// doesn't redraw every row.
struct BranchPullRequestMenu: Equatable {
    let statuses: [Ref: BranchPullRequestStatus]
    let open: @MainActor (BranchPullRequestStatus) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.statuses == rhs.statuses
    }

    /// One item per pull request or page to create one, in the order of the commit's refs: a branch and its upstream
    /// share one.
    func actions(for refs: [Ref]) -> [(title: String, status: BranchPullRequestStatus)] {
        var seen: [BranchPullRequestStatus] = []
        return refs.compactMap { ref in
            guard let status = statuses[ref], !seen.contains(status), let title = BranchPullRequestChip.action(status, branch: ref.name) else { return nil }
            seen.append(status)
            return (title, status)
        }
    }
}

extension EnvironmentValues {
    @Entry var branchPullRequestMenu: BranchPullRequestMenu?
}

/// One commit: its refs and subject, then the short ID, author and age.
struct CommitRow: View {
    let commit: Commit
    var tracking: [String: BranchTracking] = [:]
    var mark: RowMark?
    var size: ChangeSize?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                ForEach(commit.refs, id: \.self) { RefPill(ref: $0, tracking: $0.kind == .branch ? tracking[$0.name] : nil) }
                AutolinkedText(text: commit.subject)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                if let mark {
                    RowMarkIcon(mark: mark)
                }
                Text(commit.shortID).font(.caption.monospaced())
                Text("·")
                Text(commit.authorName)
                Text("·")
                Text(commit.authorDate.formatted(.relative(presentation: .named)))
                if let size {
                    Text("·")
                    ChangeSizeText(size: size)
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)
            .lineLimit(1)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

struct RefPill: View {
    let ref: Ref
    /// A local branch's upstream and ahead/behind (M7).
    var tracking: BranchTracking?

    var body: some View {
        // Long names truncate in the middle; the help tag has the whole name.
        CappedWidth(maxWidth: 220) { pill }
            .help(TrackingLabel.help(ref.name, tracking))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(TrackingLabel.spoken(Self.spoken(ref), tracking))
    }

    /// What VoiceOver reads, since Pill skips its icon: the kind of ref the icon shows, and the checked-out branch.
    nonisolated static func spoken(_ ref: Ref) -> String {
        switch ref.kind {
        case .head: "HEAD"
        case .branch: ref.isHead ? "Current branch \(ref.name)" : "Branch \(ref.name)"
        case .remoteBranch: "Remote branch \(ref.name)"
        case .tag: "Tag \(ref.name)"
        }
    }

    @ViewBuilder private var pill: some View {
        switch ref.kind {
        case .head: Pill("HEAD", systemImage: "scope", color: Theme.warning)
        case .branch:
            Pill(ref.name, systemImage: ref.isHead ? "checkmark" : "arrow.triangle.branch", color: Theme.accentStrong,
                 detail: TrackingLabel.detail(tracking), detailSystemImage: TrackingLabel.systemImage(tracking))
        case .remoteBranch: Pill(ref.name, systemImage: "cloud", color: Theme.info)
        case .tag: Pill(ref.name, systemImage: "tag", color: Theme.success)
        }
    }
}

/// How a branch shows its upstream (M7): "↑2 ↓1" when apart, nothing when in sync, a crossed-out cloud without an
/// upstream, and a cloud with an exclamation mark once the upstream branch was deleted.
enum TrackingLabel {
    static func detail(_ tracking: BranchTracking?) -> String? {
        switch tracking {
        case .tracking(_, let ahead, let behind):
            let parts = (ahead > 0 ? ["↑\(ahead)"] : []) + (behind > 0 ? ["↓\(behind)"] : [])
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        case .gone, .noUpstream, nil: return nil
        }
    }

    static func systemImage(_ tracking: BranchTracking?) -> String? {
        switch tracking {
        case .noUpstream: "icloud.slash"
        case .gone: "exclamationmark.icloud"
        case .tracking, nil: nil
        }
    }

    /// "2 commits ahead of origin/main, 1 behind", "up to date with origin/main", "no upstream".
    static func state(_ tracking: BranchTracking?) -> String? {
        switch tracking {
        case .tracking(let upstream, let ahead, let behind):
            let commits = { (count: Int) in count == 1 ? "1 commit" : "\(count) commits" }
            switch (ahead, behind) {
            case (0, 0): return "up to date with \(upstream)"
            case (_, 0): return "\(commits(ahead)) ahead of \(upstream)"
            case (0, _): return "\(commits(behind)) behind \(upstream)"
            default: return "\(commits(ahead)) ahead of \(upstream), \(behind) behind"
            }
        case .gone(let upstream): return "its upstream \(upstream) is gone"
        case .noUpstream: return "no upstream"
        case nil: return nil
        }
    }

    static func help(_ name: String, _ tracking: BranchTracking?) -> String {
        state(tracking).map { "\(name): \($0)" } ?? name
    }

    static func spoken(_ label: String, _ tracking: BranchTracking?) -> String {
        state(tracking).map { "\(label), \($0)" } ?? label
    }
}

/// A row's mark when it's one of HEAD's unpushed or unpulled commits (M7).
struct RowMarkIcon: View {
    let mark: RowMark

    var body: some View {
        switch mark {
        case .unpushed(let upstream):
            Image(systemName: "arrow.up.circle.fill")
                .foregroundStyle(Theme.accentStrong)
                .help("Not pushed to \(upstream) yet")
                .accessibilityLabel("Not pushed")
        case .unpulled(let upstream):
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(Theme.info)
                .help("On \(upstream), not pulled yet")
                .accessibilityLabel("Not pulled")
        }
    }
}

/// "+12 −3": a commit's lines added and deleted against its first parent (M7).
struct ChangeSizeText: View {
    let size: ChangeSize

    var body: some View {
        HStack(spacing: 3) {
            Text("+\(size.added)").foregroundStyle(Theme.success)
            Text("\u{2212}\(size.deleted)").foregroundStyle(Theme.danger)
        }
        .monospacedDigit()
        .help("\(size.files) \(size.files == 1 ? "file" : "files") changed")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(size.added) lines added, \(size.deleted) deleted")
    }
}
