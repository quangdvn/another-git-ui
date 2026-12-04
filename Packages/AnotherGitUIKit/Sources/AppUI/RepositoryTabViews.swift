import AppState
import GitEngine
import GitHubAPI
import SwiftUI

/// The repository page's tabs (M8): History, Branches, Tags, Stashes, Worktrees, Contributors.
struct RepositoryTabBar: View {
    let store: RepositoryStore

    var body: some View {
        // The segments when the column has room for them, else a menu, so the tabs never make the window wider.
        ViewThatFits(in: .horizontal) {
            picker
                .pickerStyle(.segmented)
                .fixedSize()
            picker
                .pickerStyle(.menu)
                .fixedSize()
        }
    }

    private var picker: some View {
        Picker("Show", selection: Binding(get: { store.tab }, set: { store.tab = $0 })) {
            ForEach(RepositoryTab.allCases) { tab in
                Text(tab.title).tag(tab)
            }
        }
        .labelsHidden()
    }
}

/// A titled group of a tab's rows, such as local and remote branches.
struct TabSection<Item: Identifiable>: Identifiable {
    let title: String?
    let items: [Item]

    var id: String { title ?? "" }
}

/// A tab's rows, one selected: ↑ and ↓ move, Return or a double click does the main thing, and each row's menu holds
/// the rest, as its VoiceOver actions too.
struct TabRows<Item: Identifiable, Row: View>: View where Item.ID == String {
    let sections: [TabSection<Item>]
    @Binding var selection: String?
    let main: (Item) -> Void
    let menu: (Item) -> [RowMenuItem]
    var appeared: (Item) -> Void = { _ in }
    @ViewBuilder let row: (Item, Bool) -> Row
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        if let title = section.title, !section.items.isEmpty {
                            Text(title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, 16)
                                .padding(.top, 12)
                                .padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(section.items) { item in
                            let isSelected = item.id == selection
                            row(item, isSelected)
                                .padding(.horizontal, 16)
                                .frame(minHeight: GraphCell.rowHeight)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                // The whole row takes clicks and its menu, not only its text.
                                .contentShape(.rect)
                                .background(isSelected ? Theme.accent.opacity(0.12) : .clear)
                                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                                .modifier(RowMenu(items: menu(item)))
                                .accessibilityAction { main(item) }
                                .id(item.id)
                                // Selects on the first click, without waiting to see whether a second comes.
                                .onTapGesture {
                                    selection = item.id
                                    isFocused = true
                                }
                                .simultaneousGesture(TapGesture(count: 2).onEnded { main(item) })
                                .onAppear { appeared(item) }
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(.downArrow) { move(1, proxy) }
            .onKeyPress(.upArrow) { move(-1, proxy) }
            .onKeyPress(.return) {
                guard let item = items.first(where: { $0.id == selection }) else { return .ignored }
                main(item)
                return .handled
            }
        }
    }

    private var items: [Item] {
        sections.flatMap(\.items)
    }

    private func move(_ offset: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let items = items
        guard !items.isEmpty else { return .ignored }
        let index = items.firstIndex { $0.id == selection } ?? (offset > 0 ? -1 : items.count)
        let next = items[min(max(index + offset, 0), items.count - 1)].id
        selection = next
        proxy.scrollTo(next)
        return .handled
    }
}

/// Shown while a tab's list loads, when it couldn't be read, or when it's empty.
struct TabPlaceholder: View {
    let text: String?
    var problem: String?

    var body: some View {
        if let problem {
            ProblemNote(message: problem, command: nil)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            Group {
                if let text {
                    Text(text)
                        .font(Theme.heading(18))
                        .foregroundStyle(Theme.textTertiary)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Local branches, then remote ones without a local branch, most recently committed first: each with its upstream
/// and how far apart they are, where it's checked out, its pull request, and its last commit (M8). The main thing
/// focuses the graph on the branch; Compare shows its changes against the default branch, with Explain.
struct BranchesTabView: View {
    let store: RepositoryStore
    let showInGraph: (Ref) -> Void
    /// A branch, and what to put it against: nil for the default branch.
    let compare: (_ head: Ref, _ base: Ref?) -> Void
    let openPullRequest: (BranchPullRequest) -> Void
    @State private var selection: String?
    @State private var cleanup: BranchCleanupStore?

    var body: some View {
        if let infos = store.branchInfos {
            if infos.isEmpty {
                TabPlaceholder(text: "No branches yet")
            } else {
                VStack(spacing: 0) {
                    if store.info?.gitHub != nil {
                        HStack {
                            Spacer()
                            Button("Clean Up Branches…", systemImage: "scissors") { cleanup = store.branchCleanupStore() }
                                .buttonStyle(.glass)
                                .help("Delete local branches whose pull request was merged or closed, after you confirm")
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                    }
                    TabRows(sections: Self.sections(infos, hiding: store.branches), selection: $selection, main: { showInGraph($0.ref) }, menu: menu,
                            appeared: { store.branchAppeared($0.ref) }) { info, isSelected in
                        BranchRow(info: info, pullRequest: store.pullRequest(of: info.ref), isOwnWorktree: info.worktree == store.info?.repository.path,
                                  openPullRequest: openPullRequest)
                    }
                }
                .sheet(isPresented: Binding(get: { cleanup != nil }, set: { if !$0 { cleanup = nil } })) {
                    if let cleanup {
                        BranchCleanupSheet(store: cleanup) { self.cleanup = nil }
                    }
                }
            }
        } else {
            TabPlaceholder(text: nil, problem: store.tabProblems[.branches])
        }
    }

    /// Local branches, then the remote branches the header's menu offers: those no local branch tracks or is named
    /// after.
    static func sections(_ infos: [BranchInfo], hiding branches: BranchList?) -> [TabSection<BranchInfo>] {
        let local = infos.filter { $0.ref.kind == .branch }
        let shownRemotes = branches.map { Set($0.remote.map(\.name)) }
        let remote = infos.filter { $0.ref.kind == .remoteBranch && (shownRemotes?.contains($0.ref.name) ?? true) }
        return [TabSection(title: "Local", items: local), TabSection(title: "Remote", items: remote)]
    }

    private func menu(_ info: BranchInfo) -> [RowMenuItem] {
        var items = [RowMenuItem(title: "Show in Graph") { showInGraph(info.ref) }]
        if !store.isCompareDefault(info.ref) {
            let base = store.compareBase(of: info.ref)
            items.append(RowMenuItem(title: "Compare with \(base?.name ?? store.defaultBranchName ?? "the Default Branch")") { compare(info.ref, base) })
        }
        if let pullRequest = store.pullRequest(of: info.ref) {
            items.append(RowMenuItem(title: "Open Pull Request #\(pullRequest.number)") { openPullRequest(pullRequest) })
        }
        return items
    }
}

struct BranchRow: View {
    let info: BranchInfo
    let pullRequest: BranchPullRequest?
    /// It's checked out in the repository's own folder, not another worktree.
    let isOwnWorktree: Bool
    let openPullRequest: (BranchPullRequest) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: info.ref.isHead ? "checkmark" : info.ref.kind == .remoteBranch ? "cloud" : "arrow.triangle.branch")
                    .foregroundStyle(info.ref.kind == .remoteBranch ? Theme.info : Theme.accentStrong)
                    .accessibilityHidden(true)
                Text(info.ref.name)
                    .fontWeight(.medium)
                    .foregroundStyle(Theme.text)
                if let state = TrackingLabel.detail(info.tracking) {
                    Text(state)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                } else if let image = TrackingLabel.systemImage(info.tracking) {
                    Image(systemName: image)
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                        .help(TrackingLabel.help(info.ref.name, info.tracking))
                }
                if let worktree = info.worktree, !isOwnWorktree {
                    Pill("in \((worktree as NSString).abbreviatingWithTildeInPath)", systemImage: "square.stack.3d.up", color: Theme.textTertiary)
                        .help("Checked out in the worktree at \(worktree)")
                }
                if let pullRequest {
                    BranchPullRequestChip(status: .pullRequest(pullRequest)) { _ in openPullRequest(pullRequest) }
                }
            }
            HStack(spacing: 6) {
                Text(info.subject)
                Text("·")
                Text(info.author)
                Text("·")
                Text(info.date.formatted(.relative(presentation: .named)))
            }
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)
        }
        .lineLimit(1)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

/// Every tag, newest first, with an annotated tag's message and its GitHub release (M8). The main thing selects the
/// tag's commit in the graph.
struct TagsTabView: View {
    let store: RepositoryStore
    let showInGraph: (Tag) -> Void
    @State private var selection: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let tags = store.tagList {
            if tags.isEmpty {
                TabPlaceholder(text: "No tags yet")
            } else {
                TabRows(sections: [TabSection(title: nil, items: tags)], selection: $selection, main: showInGraph, menu: menu,
                        appeared: { store.tagAppeared($0.name) }) { tag, _ in
                    TagRow(tag: tag, release: store.releases[tag.name] ?? nil) { openURL($0) }
                }
            }
        } else {
            TabPlaceholder(text: nil, problem: store.tabProblems[.tags])
        }
    }

    private func menu(_ tag: Tag) -> [RowMenuItem] {
        var items = [RowMenuItem(title: "Show in Graph") { showInGraph(tag) }]
        if let release = store.releases[tag.name] ?? nil {
            items.append(RowMenuItem(title: "Open the Release on GitHub") { openURL(release.url) })
        }
        return items
    }
}

struct TagRow: View {
    let tag: Tag
    let release: ReleaseSummary?
    let open: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "tag")
                    .foregroundStyle(Theme.success)
                    .accessibilityHidden(true)
                Text(tag.name)
                    .fontWeight(.medium)
                    .foregroundStyle(Theme.text)
                if let release {
                    Button { open(release.url) } label: {
                        Pill(Self.releaseTitle(release), systemImage: "shippingbox", color: release.isLatest ? Theme.success : Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help(Text(verbatim: "Open \(release.name ?? tag.name) on GitHub"))
                }
            }
            HStack(spacing: 6) {
                Text(tag.message ?? String(tag.commit.prefix(7)))
                    .font(tag.message == nil ? .caption.monospaced() : .caption)
                Text("·")
                Text(tag.date.formatted(.relative(presentation: .named)))
            }
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)
        }
        .lineLimit(1)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    /// "Release · Latest", "Pre-release", "Draft release", or "Release".
    nonisolated static func releaseTitle(_ release: ReleaseSummary) -> String {
        if release.isDraft { return "Draft release" }
        if release.isPrerelease { return "Pre-release" }
        return release.isLatest ? "Release · Latest" : "Release"
    }
}

/// Every worktree of the repository, its own folder first, with the branch or commit each has checked out (M8). A bare
/// repository's own entry has no commit to show.
struct WorktreesTabView: View {
    let store: RepositoryStore
    let showInGraph: (Worktree) -> Void
    @State private var selection: String?

    var body: some View {
        if let worktrees = store.worktreeList {
            TabRows(sections: [TabSection(title: nil, items: worktrees)], selection: $selection,
                    main: { if !$0.isBare { showInGraph($0) } }, menu: menu) { worktree, _ in
                WorktreeRow(worktree: worktree, isOwnFolder: worktree.path == store.info?.repository.path,
                            isPullRequest: store.isPullRequestWorktree(worktree))
            }
        } else {
            TabPlaceholder(text: nil, problem: store.tabProblems[.worktrees])
        }
    }

    private func menu(_ worktree: Worktree) -> [RowMenuItem] {
        let folder = URL(fileURLWithPath: worktree.path)
        let graph = worktree.isBare ? [] : [RowMenuItem(title: "Show in Graph") { showInGraph(worktree) }]
        return graph + [
            RowMenuItem(title: "Reveal in Finder") { Editor.reveal(folder) },
            RowMenuItem(title: "Open in \(Editor.chosenName)") { Editor.open(folder) },
        ]
    }
}

struct WorktreeRow: View {
    let worktree: Worktree
    let isOwnFolder: Bool
    let isPullRequest: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: isOwnFolder ? "folder" : "square.stack.3d.up")
                    .foregroundStyle(Theme.accentStrong)
                    .accessibilityHidden(true)
                Text((worktree.path as NSString).abbreviatingWithTildeInPath)
                    .font(.body.monospaced())
                    .foregroundStyle(Theme.text)
                    .truncationMode(.middle)
                if isOwnFolder {
                    Pill("This folder", color: Theme.textTertiary)
                } else if isPullRequest {
                    Pill("Pull request worktree", systemImage: "arrow.triangle.pull", color: Theme.info)
                }
            }
            Group {
                if worktree.isBare {
                    Label("Bare repository", systemImage: "archivebox")
                } else if let branch = worktree.branch {
                    Label(branch, systemImage: "arrow.triangle.branch")
                } else {
                    Label("Detached at \(worktree.head.prefix(7))", systemImage: "scope")
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)
        }
        .lineLimit(1)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

/// The repository's stashes, newest first, with the selected one's changes beside them (M8). The main thing selects a
/// stash, so a VoiceOver press shows its changes too; its menu shows the commit it was made on in the graph.
struct StashesTabView: View {
    let store: RepositoryStore
    let showBase: (Stash) -> Void
    @State private var selection: String?

    var body: some View {
        if let stashes = store.stashList {
            if stashes.isEmpty {
                TabPlaceholder(text: "No stashes")
            } else {
                FocusSplit(screen: .stashes, idealListWidth: 420) {
                    TabRows(sections: [TabSection(title: nil, items: stashes)], selection: $selection, main: { selection = $0.id }, menu: menu) { stash, _ in
                        StashRow(stash: stash)
                    }
                } detail: {
                    if let stash = stashes.first(where: { $0.id == selection }) {
                        StashDetailView(store: store.stashStore(for: stash), stash: stash)
                            .id(stash.id)
                    } else {
                        Text("Select a stash")
                            .font(Theme.heading(16))
                            .foregroundStyle(Theme.textTertiary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .overlay(alignment: .topTrailing) {
                                PaneButtons().padding(12)
                            }
                    }
                }
                // Like the graph: the newest is selected, so the detail starts with something in it.
                .onChange(of: stashes.map(\.id), initial: true) { _, ids in
                    if !ids.contains(where: { $0 == selection }) {
                        selection = ids.first
                    }
                }
            }
        } else {
            TabPlaceholder(text: nil, problem: store.tabProblems[.stashes])
        }
    }

    private func menu(_ stash: Stash) -> [RowMenuItem] {
        [RowMenuItem(title: "Show Its Base in Graph") { showBase(stash) }]
    }
}

struct StashRow: View {
    let stash: Stash

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "tray.full")
                    .foregroundStyle(Theme.accentStrong)
                    .accessibilityHidden(true)
                Text(stash.message)
                    .foregroundStyle(Theme.text)
            }
            Text(Self.details(stash))
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
        }
        .lineLimit(1)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    /// "stash@{0} · 2 hours ago · with untracked files".
    static func details(_ stash: Stash) -> String {
        var parts = [stash.name, stash.date.formatted(.relative(presentation: .named))]
        if stash.hasUntrackedFiles {
            parts.append("with untracked files")
        }
        return parts.joined(separator: " · ")
    }
}

/// Everyone who wrote commits on HEAD, most commits first, with their GitHub pictures looked up for the rows in view
/// (M8). The main thing lists their commits: History, searching for their email with `author:`.
struct ContributorsTabView: View {
    let store: RepositoryStore
    @State private var selection: String?

    var body: some View {
        if let contributors = store.contributorList {
            if contributors.isEmpty {
                TabPlaceholder(text: "No commits yet")
            } else {
                TabRows(sections: [TabSection(title: nil, items: contributors)], selection: $selection, main: store.showCommits(by:), menu: menu,
                        appeared: store.contributorAppeared) { contributor, _ in
                    ContributorRow(contributor: contributor, avatarURL: store.contributorAvatars[contributor.id] ?? nil)
                }
            }
        } else {
            TabPlaceholder(text: nil, problem: store.tabProblems[.contributors])
        }
    }

    private func menu(_ contributor: Contributor) -> [RowMenuItem] {
        [RowMenuItem(title: "Show Their Commits") { store.showCommits(by: contributor) }]
    }
}

struct ContributorRow: View {
    let contributor: Contributor
    let avatarURL: URL?

    var body: some View {
        HStack(spacing: 10) {
            Avatar(url: avatarURL, login: contributor.name, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(contributor.name)
                    .foregroundStyle(Theme.text)
                Text(contributor.email)
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 3) {
                Text(contributor.commits == 1 ? "1 commit" : "\(contributor.commits.formatted()) commits")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                Text("Last \(contributor.newestDate.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .lineLimit(1)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}
