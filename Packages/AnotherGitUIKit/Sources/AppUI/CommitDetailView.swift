import AppKit
import AppState
import Diff
import GitEngine
import GitHubAPI
import Highlight
import SwiftUI

/// A commit: its message, author and committer, then every changed file's diff (against the first parent).
struct CommitDetailView: View {
    @State private var store: CommitStore
    let gitHub: GitHubRepository?
    /// Shows only this file (from a file's history) until "Show all files".
    let focus: String?
    /// Opens a history or a blame from the diff's context menus.
    let onOpen: ((RepositoryDestination) -> Void)?
    @AppStorage("diffLayout") private var layout: DiffLayout = .unified
    @State private var toggled: Set<String> = []
    @State private var items: [DiffItem] = []
    @State private var syntax: [String: [Int: [SyntaxToken]]] = [:]
    @State private var showsAllFiles = false
    @Environment(\.openURL) private var openURL

    init(store: CommitStore, gitHub: GitHubRepository?, focus: String? = nil, onOpen: ((RepositoryDestination) -> Void)? = nil) {
        _store = State(initialValue: store)
        self.gitHub = gitHub
        self.focus = focus
        self.onOpen = onOpen
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                CommitHeader(commit: store.commit, detail: store.detail, authorAvatarURL: store.authorAvatarURL,
                             openOnGitHub: commitURL.map { url in { openURL(url) } },
                             explain: store.explanation.start, isExplaining: store.explanation.isWorking)
                    .padding(20)
                if store.explanation.state != .idle {
                    SummaryCard(store: store.explanation)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                }
                if let error = store.error {
                    ProblemNote(message: error, command: nil)
                        .padding(.horizontal, 20)
                } else if let detail = store.detail {
                    ChangesBar(files: files, layout: $layout)
                    if isFocused, detail.files.count > files.count {
                        Button("Show all \(detail.files.count) files") { showsAllFiles = true }
                            .buttonStyle(.link)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 8)
                    }
                    Rectangle().fill(Theme.border).frame(height: 1)
                    if detail.isPatchTooLarge {
                        Text("This commit's diff is too large to show, so its files are listed without their changes.")
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(20)
                    } else if detail.files.isEmpty {
                        // Common for merges such as "Sync with …", whose tree matches the first parent's.
                        Text(store.commit.parents.count > 1 ? "No file changes against the first parent." : "No file changes.")
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(20)
                    }
                    DiffRows(items: items, layout: layout, toggle: toggle, openOnGitHub: commitURL.map { url in { openURL(url) } }, syntax: syntax,
                             onHistory: onOpen.map { open in { request in destination(for: request).map(open) } }) { _ in
                        EmptyView()
                    } composer: { _, _ in
                        EmptyView()
                    }
                    .padding(.bottom, 24)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(40)
                }
            }
        }
        .background(Theme.canvas)
        .task { await store.load() }
        // A summary of a commit that's no longer shown would only keep the model busy.
        .onDisappear { store.explanation.cancel() }
        .task(id: itemsKey) {
            items = DiffItem.make(files, layout: layout, toggled: toggled)
        }
        .task(id: store.detail?.files.count) {
            await highlightDiff(files) { syntax = $0 }
        }
    }

    private var isFocused: Bool { focus != nil && !showsAllFiles }

    private var files: [PullRequestFile] {
        let all = store.detail?.files ?? []
        let shown = isFocused ? all.filter { $0.path == focus || $0.previousPath == focus } : all
        return shown.map(PullRequestFile.init(changed:))
    }

    private var itemsKey: String {
        "\(store.detail?.files.count ?? -1)|\(layout)|\(toggled.sorted())|\(isFocused)"
    }

    /// Lines on the new side are traced from this commit; deleted lines, hunks that only delete, and files this commit
    /// deleted, from its first parent, under the file's old path if it was renamed.
    private func destination(for request: HistoryRequest) -> RepositoryDestination? {
        let commit = store.commit
        let parent = commit.parents.first
        let file = { (path: String) in store.detail?.files.first { $0.path == path } }
        let oldPath = { (path: String) in file(path)?.previousPath ?? path }
        switch request {
        case .file(let path):
            return .history(.file(path: path, revision: commit.id))
        case .blame(let path):
            if file(path)?.status == .deleted {
                return parent.map { .blame(path: oldPath(path), revision: $0) }
            }
            return .blame(path: path, revision: commit.id)
        case .line(let path, let line):
            if line.kind == .deletion {
                guard let number = line.oldLine, let parent else { return nil }
                return .history(.lines(path: oldPath(path), lines: number...number, revision: parent))
            }
            return line.newLine.map { .history(.lines(path: path, lines: $0...$0, revision: commit.id)) }
        case .hunk(let path, let hunk):
            if hunk.newCount > 0 {
                return .history(.lines(path: path, lines: hunk.newStart...(hunk.newStart + hunk.newCount - 1), revision: commit.id))
            }
            guard hunk.oldCount > 0, let parent else { return nil }
            return .history(.lines(path: oldPath(path), lines: hunk.oldStart...(hunk.oldStart + hunk.oldCount - 1), revision: parent))
        }
    }

    /// GitHub shows the commit only once it's pushed; an unpushed one gives a 404 there.
    private var commitURL: URL? {
        gitHub.flatMap { URL(string: "https://\($0.host)/\($0.owner)/\($0.name)/commit/\(store.commit.id)") }
    }

    private func toggle(_ path: String) {
        if toggled.contains(path) {
            toggled.remove(path)
        } else {
            toggled.insert(path)
        }
    }
}

struct CommitHeader: View {
    let commit: Commit
    let detail: CommitDetail?
    /// The author's GitHub picture, if GitHub knows their email (CR-17); otherwise their initial.
    var authorAvatarURL: URL?
    let openOnGitHub: (() -> Void)?
    var explain: (() -> Void)?
    var isExplaining = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                AutolinkedText(text: commit.subject, showsReferences: true)
                    .font(Theme.heading(20))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PaneButtons()
            }
            if let body = detail?.body, !body.isEmpty {
                AutolinkedText(text: body, showsReferences: true)
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The author line gives way first: it truncates, then the buttons drop their titles.
            HStack(spacing: 8) {
                Avatar(url: authorAvatarURL, login: commit.authorName, size: 22)
                Text(people)
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .help(people)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                AdaptiveButtons {
                    if let explain {
                        Button("Explain", systemImage: "sparkles", action: explain)
                            .disabled(isExplaining)
                            .help("Summarize this commit with Apple Intelligence, on this Mac")
                    }
                    if let openOnGitHub {
                        Button("Open on GitHub", systemImage: "arrow.up.right.square", action: openOnGitHub)
                            .help("Open this commit on GitHub")
                    }
                }
                .buttonStyle(.glass)
            }
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(commit.refs, id: \.self) { RefPill(ref: $0) }
                HStack(spacing: 4) {
                    Text(commit.id.prefix(12))
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.textTertiary)
                        .textSelection(.enabled)
                        .help(commit.id)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(commit.id, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help("Copy the full commit ID")
                    .accessibilityLabel("Copy the full commit ID")
                }
                .fixedSize()
                if !commit.parents.isEmpty {
                    HStack(spacing: 6) {
                        Text(commit.parents.count > 1 ? "Parents" : "Parent")
                            .font(.caption)
                            .foregroundStyle(Theme.textTertiary)
                        ForEach(commit.parents, id: \.self) { parent in
                            Text(parent.prefix(7))
                                .font(.caption.monospaced())
                                .foregroundStyle(Theme.textTertiary)
                                .textSelection(.enabled)
                        }
                    }
                    .fixedSize()
                }
            }
        }
    }

    private var people: String {
        let authored = "\(commit.authorName) authored \(commit.authorDate.formatted(.relative(presentation: .named)))"
        guard let detail, detail.committerName != commit.authorName else { return authored }
        return "\(authored) · \(detail.committerName) committed \(detail.committerDate.formatted(.relative(presentation: .named)))"
    }
}

/// How many files changed, with their lines added and removed, and the unified/split switch.
struct ChangesBar: View {
    let files: [PullRequestFile]
    /// Files counted once each where `files` lists one twice, as the working changes do with a file that's partly
    /// staged (M7).
    var fileCount: Int?
    @Binding var layout: DiffLayout

    var body: some View {
        HStack(spacing: 12) {
            // Narrow panes get the short label, then go without the line counts; the label never truncates ("23…"),
            // and counts never break across lines (BF-05, BF-14).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(count == 1 ? "1 file changed" : "\(count) files changed")
                    counts
                }
                HStack(spacing: 12) {
                    Text(shortLabel)
                    counts
                }
                Text(shortLabel)
                    .fixedSize()
            }
            .lineLimit(1)
            .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 8)
            Picker("Layout", selection: $layout) {
                Text("Unified").tag(DiffLayout.unified)
                Text("Split").tag(DiffLayout.split)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 160)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private var count: Int { fileCount ?? files.count }

    private var shortLabel: String {
        count == 1 ? "1 file" : "\(count) files"
    }

    private var counts: some View {
        HStack(spacing: 3) {
            Text("+\(files.reduce(0) { $0 + $1.additions })").foregroundStyle(Theme.success)
            Text("−\(files.reduce(0) { $0 + $1.deletions })").foregroundStyle(Theme.danger)
        }
        .font(.callout.monospacedDigit())
        .fixedSize()
    }
}

extension PullRequestFile {
    /// A local change in the shape the diff view takes, with GitHub's status names.
    init(changed file: ChangedFile) {
        let status = switch file.status {
        case .added: "added"
        case .deleted: "removed"
        case .modified: "modified"
        case .renamed: "renamed"
        case .copied: "copied"
        case .typeChanged: "changed"
        case .unmerged: "conflicted"
        }
        self.init(path: file.path, previousPath: file.previousPath, status: status, additions: file.additions, deletions: file.deletions,
                  hunks: file.hunks, isBinary: file.isBinary)
    }
}
