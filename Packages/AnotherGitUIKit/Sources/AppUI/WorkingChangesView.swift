import AppState
import Diff
import GitEngine
import GitHubAPI
import Highlight
import SwiftUI

/// The uncommitted changes (M7), read-only: what's staged, what isn't and the untracked files, each in the diff view.
/// The three diffs share one lazy stack, each with its own folds and colors, since a partly staged file is in two.
struct WorkingChangesView: View {
    @State private var store: WorkingChangesStore
    let status: WorkingStatus
    /// Counts up when the changes may have changed, so they're read again.
    let revision: Int
    @AppStorage("diffLayout") private var layout: DiffLayout = .unified
    @State private var toggled: [Part: Set<String>] = [:]
    @State private var items: [Part: [DiffItem]] = [:]
    @State private var syntax: [Part: [String: [Int: [SyntaxToken]]]] = [:]

    enum Part: String, CaseIterable {
        case staged = "Staged"
        case unstaged = "Not staged"
        case untracked = "Untracked"
    }

    init(store: WorkingChangesStore, status: WorkingStatus, revision: Int) {
        _store = State(initialValue: store)
        self.status = status
        self.revision = revision
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                WorkingChangesHeader(title: store.title, status: status, explain: store.explanation.start, isExplaining: store.explanation.isWorking)
                    .padding(20)
                if store.explanation.state != .idle {
                    SummaryCard(store: store.explanation)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                }
                if let error = store.error {
                    ProblemNote(message: error, command: nil)
                        .padding(.horizontal, 20)
                } else if let changes = store.changes {
                    let all = changes.staged + changes.unstaged + changes.untracked
                    ChangesBar(files: all.map(PullRequestFile.init(changed:)), fileCount: Set(all.map(\.path)).count, layout: $layout)
                    Rectangle().fill(Theme.border).frame(height: 1)
                    if changes.isPatchTooLarge {
                        Text("These changes are too large to show, so their files are listed without them.")
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(20)
                    }
                    ForEach(Part.allCases.filter { !Self.files($0, in: changes).isEmpty }, id: \.self) { part in
                        WorkingChangesSectionHeading(title: part.rawValue, count: Self.files(part, in: changes).count)
                        DiffRows(items: items[part] ?? [], layout: layout, toggle: { toggle($0, in: part) }, openOnGitHub: nil, syntax: syntax[part] ?? [:]) { _ in
                            EmptyView()
                        } composer: { _, _ in
                            EmptyView()
                        }
                        .rows
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(40)
                }
            }
            .padding(.bottom, 24)
        }
        .background(Theme.canvas)
        .task(id: revision) { await store.load(status) }
        .task(id: "\(store.loads)|\(layout)|\(Part.allCases.map { toggled[$0]?.sorted() ?? [] })") {
            guard let changes = store.changes else { return }
            items = Dictionary(uniqueKeysWithValues: Part.allCases.map { part in
                (part, DiffItem.make(Self.files(part, in: changes), layout: layout, toggled: toggled[part] ?? []))
            })
        }
        .task(id: store.loads) {
            guard let changes = store.changes else { return }
            for part in Part.allCases {
                await highlightDiff(Self.files(part, in: changes)) { syntax[part] = $0 }
            }
        }
        // A summary of changes that are no longer shown would only keep the model busy.
        .onDisappear { store.explanation.cancel() }
    }

    static func files(_ part: Part, in changes: WorkingChanges) -> [PullRequestFile] {
        let files = switch part {
        case .staged: changes.staged
        case .unstaged: changes.unstaged
        case .untracked: changes.untracked
        }
        return files.map(PullRequestFile.init(changed:))
    }

    private func toggle(_ path: String, in part: Part) {
        if toggled[part, default: []].contains(path) {
            toggled[part]?.remove(path)
        } else {
            toggled[part, default: []].insert(path)
        }
    }
}

struct WorkingChangesHeader: View {
    /// "Uncommitted changes on main".
    let title: String
    let status: WorkingStatus
    var explain: (() -> Void)?
    var isExplaining = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Working changes")
                    .font(Theme.heading(20))
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PaneButtons()
            }
            Text("\(title). They're read-only here: stage, commit or discard them in your editor or a terminal.")
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(Self.pills(status), id: \.title) { pill in
                        Pill(pill.title, systemImage: pill.systemImage, color: pill.color)
                    }
                }
                Spacer(minLength: 8)
                if let explain {
                    AdaptiveButtons {
                        Button("Explain", systemImage: "sparkles", action: explain)
                            .disabled(isExplaining)
                            .help("Summarize these changes with Apple Intelligence, on this Mac")
                    }
                    .buttonStyle(.glass)
                }
            }
        }
    }

    static func pills(_ status: WorkingStatus) -> [(title: String, systemImage: String, color: Color)] {
        [
            (status.conflicted, "in conflict", "exclamationmark.triangle", Theme.danger),
            (status.staged, "staged", "checkmark.circle", Theme.success),
            (status.unstaged, "not staged", "pencil", Theme.warning),
            (status.untracked, "untracked", "plus.circle", Theme.info),
        ]
        .filter { $0.0 > 0 }
        .map { ("\($0.0) \($0.1)", $0.2, $0.3) }
    }
}

/// A kind of uncommitted change's heading, such as "Staged 2".
struct WorkingChangesSectionHeading: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.text)
            Text("\(count)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
