import AppState
import GitEngine
import GitHubAPI
import Highlight
import SwiftUI

/// Two refs side by side: the head's commits the base lacks, the base's the head lacks, and what merging the head
/// would bring in (the changes since they forked, `base...head`).
struct CompareView: View {
    @State private var store: CompareStore
    let repository: RepositoryStore
    let onOpen: (RepositoryDestination) -> Void
    let onClose: () -> Void
    @State private var selection: String?
    @State private var items: [DiffItem] = []
    @State private var toggled: Set<String> = []
    @State private var syntax: [String: [Int: [SyntaxToken]]] = [:]
    @AppStorage("diffLayout") private var layout: DiffLayout = .unified
    @State private var showsReleaseNotes = false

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
                    // Long ref names shorten the pickers instead of wrapping the title.
                    .fixedSize()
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
                // The head's commits the base lacks, as Markdown (M8).
                Button("Release Notes", systemImage: "list.bullet.rectangle") { showsReleaseNotes = true }
                    .buttonStyle(.glass)
                    .disabled((store.comparison?.ahead ?? 0) == 0)
                    .help("Write release notes for the head's commits the base lacks, grouped by Conventional Commit type")
                // The head's changes against the base, as a branch's (M8).
                Button("Explain", systemImage: "sparkles", action: store.explanation.start)
                    .buttonStyle(.glass)
                    .disabled(store.comparison?.files?.isEmpty ?? true || store.explanation.isWorking)
                    .help("Summarize the head's changes against the base with Apple Intelligence, on this Mac")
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
            } else if let emptiness = store.emptiness {
                CompareEmptyNote(emptiness: emptiness)
            } else if let base = store.base, let head = store.head {
                CompareSummary(comparison: store.comparison, base: base, head: head, tab: $store.tab)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                if store.explanation.state != .idle {
                    ComparisonSummary(store: store.explanation)
                }
                Rectangle().fill(Theme.border).frame(height: 1)
                if let comparison = store.comparison {
                    switch store.tab {
                    case .ahead: commits(comparison.aheadCommits, empty: "\(head.name) has nothing that \(base.name) lacks.")
                    case .behind: commits(comparison.behindCommits, empty: "\(base.name) has nothing that \(head.name) lacks.")
                    case .files: files(comparison)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.canvas)
        .sheet(isPresented: $showsReleaseNotes) {
            ReleaseNotesSheet(store: store, gitHub: repository.info?.gitHub) { showsReleaseNotes = false }
        }
        .task { await store.load() }
        // A comparison that's no longer shown would only keep git busy.
        .onDisappear {
            store.cancel()
            store.explanation.cancel()
        }
        .task(id: itemsKey) {
            let files = (store.comparison?.files ?? []).map(PullRequestFile.init(changed:))
            items = DiffItem.make(files, layout: layout, toggled: toggled)
        }
        .task(id: store.comparison?.files?.map(\.path)) {
            await highlightDiff((store.comparison?.files ?? []).map(PullRequestFile.init(changed:))) { syntax = $0 }
        }
    }

    private var itemsKey: String {
        "\(store.base?.fullName ?? "")|\(store.head?.fullName ?? "")|\(store.comparison?.files?.count ?? -1)|\(layout)|\(toggled.sorted())"
    }

    @ViewBuilder private func commits(_ commits: [Commit], empty: String) -> some View {
        if commits.isEmpty {
            Text(empty)
                .font(Theme.heading(16))
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            FocusSplit(screen: .compare, idealListWidth: 420) {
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
                .modifier(ReopensDetail())
            } detail: {
                if let commit = commits.first(where: { $0.id == selection }) {
                    CommitDetailView(store: repository.commitStore(for: commit), gitHub: repository.info?.gitHub, onOpen: onOpen)
                        .id(commit.id)
                } else {
                    Text("Select a commit")
                        .font(Theme.heading(16))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .topTrailing) {
                            PaneButtons().padding(12)
                        }
                }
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
        } else if let files = comparison.files {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ChangesBar(files: files.map(PullRequestFile.init(changed:)), layout: $layout)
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
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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

/// The summary over a comparison, in a box as tall as the card up to `maxHeight`, scrolling past that. Laid out in
/// the view itself, a long summary made the window's content taller than the screen: each line's height counts at
/// the narrowest width, where its text wraps at every few characters.
struct ComparisonSummary: View {
    let store: SummaryStore
    static let maxHeight: CGFloat = 240
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            SummaryCard(store: store)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, Self.maxHeight))
    }
}

/// Why there's nothing to compare, where a spinner would otherwise never stop (BF-12).
struct CompareEmptyNote: View {
    let emptiness: CompareStore.Emptiness

    var body: some View {
        Text(emptiness == .noCommits ? "No commits yet" : "Only one branch, so there's nothing to compare it with yet")
            .font(Theme.heading(16))
            .foregroundStyle(Theme.textTertiary)
            .multilineTextAlignment(.center)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// "feature is 2 commits ahead of and 1 behind main", and the tabs for each side and the files. Until the comparison
/// arrives it says "Comparing…" (BF-12).
struct CompareSummary: View {
    /// Nil while comparing.
    let comparison: Comparison?
    let base: Ref
    let head: Ref
    @Binding var tab: CompareStore.Tab

    var body: some View {
        HStack(spacing: 12) {
            Text(Self.sentence(comparison, base: base, head: head))
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Picker("Show", selection: $tab) {
                Text(comparison.map { "\($0.ahead.formatted()) ahead" } ?? "Ahead").tag(CompareStore.Tab.ahead)
                Text(comparison.map { "\($0.behind.formatted()) behind" } ?? "Behind").tag(CompareStore.Tab.behind)
                Text(Self.filesLabel(comparison?.files)).tag(CompareStore.Tab.files)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
        }
    }

    /// The counts are grouped as in the tabs ("3,609").
    nonisolated static func sentence(_ comparison: Comparison?, base: Ref, head: Ref) -> String {
        guard let comparison else { return "Comparing…" }
        if comparison.ahead == 0, comparison.behind == 0 {
            return "\(head.name) and \(base.name) point at the same history."
        }
        let ahead = comparison.ahead == 1 ? "1 commit" : "\(comparison.ahead.formatted()) commits"
        return "\(head.name) is \(ahead) ahead of and \(comparison.behind.formatted()) behind \(base.name)."
    }

    /// "Files" until they're loaded.
    nonisolated static func filesLabel(_ files: [ChangedFile]?) -> String {
        guard let files else { return "Files" }
        return files.count == 1 ? "1 file" : "\(files.count.formatted()) files"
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
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .help(selection.map { "\(title): \($0.name)" } ?? title)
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
