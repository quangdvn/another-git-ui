import AppState
import Diff
import GitEngine
import GitHubAPI
import Highlight
import SwiftUI

/// The history of one file, or of some of its lines: the commits on the left, the selected one's diff on the right.
struct ScopedHistoryView: View {
    @State private var store: ScopedHistoryStore
    let repository: RepositoryStore
    let onOpen: (RepositoryDestination) -> Void
    let onClose: () -> Void
    @State private var selection: String?
    /// A file's commits on a timeline, in place of the list (M8).
    @State private var showsTimeline = false
    /// A commit chosen on the timeline, which the list scrolls to once it holds it.
    @State private var scrollTarget: String?
    @Environment(\.editorOpener) private var editor

    init(store: ScopedHistoryStore, repository: RepositoryStore, onOpen: @escaping (RepositoryDestination) -> Void, onClose: @escaping () -> Void) {
        _store = State(initialValue: store)
        self.repository = repository
        self.onOpen = onOpen
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: isLines ? "text.line.first.and.arrowtriangle.forward" : "clock.arrow.circlepath")
                    .foregroundStyle(Theme.accentStrong)
                Text(title)
                    .font(Theme.heading(16))
                    .foregroundStyle(Theme.text)
                Text(store.scope.path)
                    .font(.callout.monospaced())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if store.isLoading {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                if case .file = store.scope {
                    Picker("Show", selection: $showsTimeline) {
                        Text("Commits").tag(false)
                        Text("Timeline").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if let editor, editor.canOpen(store.scope.path) {
                    Button("Open in \(editor.name)") { editor.open(store.scope.path, line: firstLine) }
                        .help(editor.title(line: firstLine))
                }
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
            } else if showsTimeline {
                fileTimeline
            } else {
                FocusSplit(screen: .history, idealListWidth: 420) {
                    list
                } detail: {
                    detail
                }
            }
        }
        .background(Theme.canvas)
        .task { await store.load() }
        .task(id: showsTimeline) {
            if showsTimeline {
                await store.loadTimeline()
            }
        }
        .onChange(of: firstID, initial: true) { _, first in
            if selection == nil {
                selection = first
            }
        }
    }

    private var isLines: Bool {
        guard case .lines = store.scope else { return false }
        return true
    }

    /// Where the editor opens the file: the first of the lines, or the top.
    private var firstLine: Int {
        guard case .lines(_, let lines, _) = store.scope else { return 1 }
        return lines.lowerBound
    }

    private var title: String {
        switch store.scope {
        case .file: "History of"
        case .lines(_, let lines, _): lines.count == 1 ? "History of line \(lines.lowerBound) in" : "History of lines \(lines.lowerBound)–\(lines.upperBound) in"
        }
    }

    private var firstID: String? {
        store.fileRevisions.first?.id ?? store.lineRevisions.first?.id
    }

    @ViewBuilder private var fileTimeline: some View {
        if let problem = store.timelineError {
            ProblemNote(message: problem, command: nil)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if let commits = store.timeline {
            if commits.isEmpty {
                Text("No commits changed this.")
                    .font(Theme.heading(16))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TimelineSection(commits: commits, caption: TimelineSection.caption(commits, whose: "The file's", isTruncated: store.timelineIsTruncated),
                                hint: "A dot's size is how many lines its commit changed in the file. Click one to show it.") { commit in
                    selection = commit.id
                    scrollTarget = commit.id
                    showsTimeline = false
                    Task { await store.reveal(commit.id) }
                }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var list: some View {
        if firstID == nil, !store.isLoading {
            Text("No commits changed this.")
                .font(Theme.heading(16))
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                fileList
                    // Only while it's still the selection: a row clicked meanwhile keeps the list where it is (review).
                    .task(id: "\(scrollTarget ?? "")|\(store.fileRevisions.count)") {
                        guard let target = scrollTarget, target == selection else {
                            scrollTarget = nil
                            return
                        }
                        guard store.fileRevisions.contains(where: { $0.id == target }) else { return }
                        proxy.scrollTo(target, anchor: .center)
                        scrollTarget = nil
                    }
            }
            .modifier(ReopensDetail())
        }
    }

    private var fileList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(store.fileRevisions) { revision in
                    ScopedRow(commit: revision.commit, note: Self.note(revision.change), isSelected: revision.id == selection) {
                        selection = revision.id
                    }
                    .onAppear {
                        if revision.id == store.fileRevisions.last?.id {
                            Task { await store.loadMore() }
                        }
                    }
                }
                ForEach(store.lineRevisions) { revision in
                    ScopedRow(commit: revision.commit, note: nil, isSelected: revision.id == selection) {
                        selection = revision.id
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder private var detail: some View {
        if let revision = store.fileRevisions.first(where: { $0.id == selection }) {
            CommitDetailView(store: repository.commitStore(for: revision.commit), gitHub: repository.info?.gitHub, focus: revision.change.path, onOpen: onOpen)
                .id(revision.id)
        } else if let revision = store.lineRevisions.first(where: { $0.id == selection }) {
            LineRevisionView(revision: revision, path: store.scope.path)
                .id(revision.id)
        } else {
            Color.clear
        }
    }

    static func note(_ change: ChangedFile) -> String? {
        switch change.status {
        case .added: "Added"
        case .deleted: "Deleted"
        case .renamed: change.previousPath.map { "Renamed from \($0)" }
        case .copied: change.previousPath.map { "Copied from \($0)" }
        case .modified, .typeChanged, .unmerged: nil
        }
    }
}

/// A commit in a scoped history, with a note such as "Renamed from …".
struct ScopedRow: View {
    let commit: Commit
    let note: String?
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CommitRow(commit: commit)
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Theme.accentStrong)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Theme.accent.opacity(0.12) : .clear)
        .contentShape(.rect)
        .onTapGesture(perform: select)
        // One VoiceOver element that selects the commit, as a click does.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
    }
}

/// How one commit changed the tracked lines: its subject and author, then only the hunks for those lines.
struct LineRevisionView: View {
    let revision: LineRevision
    let path: String
    @State private var syntax: [String: [Int: [SyntaxToken]]] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CommitHeader(commit: revision.commit, detail: nil, openOnGitHub: nil)
                    .padding(20)
                Rectangle().fill(Theme.border).frame(height: 1)
                DiffRows(items: DiffItem.make(files, layout: .unified, toggled: []), layout: .unified, toggle: { _ in }, openOnGitHub: nil, syntax: syntax) { _ in
                    EmptyView()
                } composer: { _, _ in
                    EmptyView()
                }
                .padding(.bottom, 24)
            }
        }
        .background(Theme.canvas)
        .task { await highlightDiff(files) { syntax = $0 } }
    }

    private var files: [PullRequestFile] {
        let lines = revision.hunks.flatMap(\.lines)
        return [PullRequestFile(path: path, previousPath: nil, status: "modified", additions: lines.count(where: { $0.kind == .addition }),
                                deletions: lines.count(where: { $0.kind == .deletion }), hunks: revision.hunks)]
    }
}
