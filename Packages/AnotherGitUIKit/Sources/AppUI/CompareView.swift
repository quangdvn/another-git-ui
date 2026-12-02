import AppState
import GitEngine
import GitHubAPI
import Highlight
import SwiftUI

/// Two refs side by side: the head's commits the base lacks, the base's the head lacks, and what merging the head
/// would bring in (the changes since they forked, `base...head`).
struct CompareView: View {
    enum Tab: Hashable {
        case ahead
        case behind
        case files
    }

    @State private var store: CompareStore
    let repository: RepositoryStore
    let onOpen: (RepositoryDestination) -> Void
    let onClose: () -> Void
    @State private var tab: Tab = .ahead
    @State private var selection: String?
    @State private var items: [DiffItem] = []
    @State private var toggled: Set<String> = []
    @State private var syntax: [String: [Int: [SyntaxToken]]] = [:]
    @AppStorage("diffLayout") private var layout: DiffLayout = .unified

    init(store: CompareStore, repository: RepositoryStore, onOpen: @escaping (RepositoryDestination) -> Void, onClose: @escaping () -> Void) {
        _store = State(initialValue: store)
        self.repository = repository
        self.onOpen = onOpen
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.left.arrow.right")
                    .foregroundStyle(Theme.accentStrong)
                Text("Compare")
                    .font(Theme.heading(16))
                    .foregroundStyle(Theme.text)
                RefPicker(title: "Base", refs: store.refs, selection: store.base) { ref in Task { await store.choose(base: ref) } }
                Image(systemName: "arrow.left")
                    .foregroundStyle(Theme.textTertiary)
                RefPicker(title: "Head", refs: store.refs, selection: store.head) { ref in Task { await store.choose(head: ref) } }
                Button {
                    Task { await store.swap() }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .help("Swap base and head")
                .accessibilityLabel("Swap base and head")
                if store.isComparing {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            Rectangle().fill(Theme.border).frame(height: 1)
            if let error = store.error {
                ProblemNote(message: error, command: nil)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let comparison = store.comparison, let base = store.base, let head = store.head {
                CompareSummary(comparison: comparison, base: base, head: head, tab: $tab)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                Rectangle().fill(Theme.border).frame(height: 1)
                switch tab {
                case .ahead: commits(comparison.aheadCommits, empty: "\(head.name) has nothing that \(base.name) lacks.")
                case .behind: commits(comparison.behindCommits, empty: "\(base.name) has nothing that \(head.name) lacks.")
                case .files: files(comparison)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.canvas)
        .task { await store.load() }
        .task(id: itemsKey) {
            let files = (store.comparison?.files ?? []).map(PullRequestFile.init(changed:))
            items = DiffItem.make(files, layout: layout, toggled: toggled)
        }
        .task(id: store.comparison?.files.map(\.path)) {
            await highlightDiff((store.comparison?.files ?? []).map(PullRequestFile.init(changed:))) { syntax = $0 }
        }
    }

    private var itemsKey: String {
        "\(store.base?.fullName ?? "")|\(store.head?.fullName ?? "")|\(store.comparison?.files.count ?? -1)|\(layout)|\(toggled.sorted())"
    }

    @ViewBuilder private func commits(_ commits: [Commit], empty: String) -> some View {
        if commits.isEmpty {
            Text(empty)
                .font(Theme.heading(16))
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HSplitView {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(commits) { commit in
                            ScopedRow(commit: commit, note: nil, isSelected: commit.id == selection) {
                                selection = commit.id
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .frame(minWidth: SplitWidths.list, idealWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                ZStack {
                    if let commit = commits.first(where: { $0.id == selection }) {
                        CommitDetailView(store: repository.commitStore(for: commit), gitHub: repository.info?.gitHub, onOpen: onOpen)
                            .id(commit.id)
                    } else {
                        Text("Select a commit")
                            .font(Theme.heading(16))
                            .foregroundStyle(Theme.textTertiary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(minWidth: SplitWidths.detail, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private func files(_ comparison: Comparison) -> some View {
        if !comparison.hasMergeBase {
            Text("These histories share no commit, so there's nothing to diff since they forked.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ChangesBar(files: comparison.files.map(PullRequestFile.init(changed:)), layout: $layout)
                    Rectangle().fill(Theme.border).frame(height: 1)
                    if comparison.isPatchTooLarge {
                        Text("The diff is too large to show, so the files are listed without their changes.")
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(20)
                    }
                    DiffRows(items: items, layout: layout, toggle: toggle, openOnGitHub: nil, syntax: syntax) { _ in
                        EmptyView()
                    } composer: { _, _ in
                        EmptyView()
                    }
                    .padding(.bottom, 24)
                }
            }
        }
    }

    private func toggle(_ path: String) {
        if toggled.contains(path) {
            toggled.remove(path)
        } else {
            toggled.insert(path)
        }
    }
}

/// "feature is 2 commits ahead of and 1 behind main", and the tabs for each side and the files.
struct CompareSummary: View {
    let comparison: Comparison
    let base: Ref
    let head: Ref
    @Binding var tab: CompareView.Tab

    var body: some View {
        HStack(spacing: 12) {
            Text(sentence)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Picker("Show", selection: $tab) {
                Text("\(comparison.ahead) ahead").tag(CompareView.Tab.ahead)
                Text("\(comparison.behind) behind").tag(CompareView.Tab.behind)
                Text(comparison.files.count == 1 ? "1 file" : "\(comparison.files.count) files").tag(CompareView.Tab.files)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
        }
    }

    private var sentence: String {
        let ahead = comparison.ahead == 1 ? "1 commit" : "\(comparison.ahead) commits"
        if comparison.ahead == 0, comparison.behind == 0 {
            return "\(head.name) and \(base.name) point at the same history."
        }
        return "\(head.name) is \(ahead) ahead of and \(comparison.behind) behind \(base.name)."
    }
}

/// A menu of branches, remote branches and the most recent tags.
struct RefPicker: View {
    let title: String
    let refs: [Ref]
    let selection: Ref?
    let choose: (Ref) -> Void

    var body: some View {
        Menu {
            section("Branches", refs.filter { $0.kind == .branch })
            section("Remote branches", refs.filter { $0.kind == .remoteBranch })
            // Repositories can have thousands of tags; the newest are the ones compared.
            section("Tags", Array(refs.filter { $0.kind == .tag }.prefix(100)))
        } label: {
            Text(selection?.name ?? title)
                .font(.callout.monospaced())
        }
        .fixedSize()
        .help(title)
    }

    @ViewBuilder private func section(_ name: String, _ refs: [Ref]) -> some View {
        if !refs.isEmpty {
            Section(name) {
                ForEach(refs, id: \.self) { ref in
                    Button(ref.isHead ? "\(ref.name) (current)" : ref.name) { choose(ref) }
                }
            }
        }
    }
}
