import AppState
import Diff
import GitEngine
import GitHubAPI
import Highlight
import SwiftUI

/// A stash's changes (M8), read-only: its tracked files against the commit it was made on, then the untracked files it
/// holds, each part with its own folds and colors in one lazy stack. Applying, popping and dropping are M14's.
struct StashDetailView: View {
    @State private var store: StashStore
    /// The stash as the list has it now: its `stash@{n}` shifts when another is pushed or dropped, while the view and
    /// its store, made for the stash's commit, stay.
    let stash: Stash
    @AppStorage("diffLayout") private var layout: DiffLayout = .unified
    @State private var toggled: [Part: Set<String>] = [:]
    @State private var items: [Part: [DiffItem]] = [:]
    @State private var syntax: [Part: [String: [Int: [SyntaxToken]]]] = [:]

    enum Part: String, CaseIterable {
        case tracked = "Changes"
        case untracked = "Untracked"
    }

    init(store: StashStore, stash: Stash) {
        _store = State(initialValue: store)
        self.stash = stash
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                StashHeader(stash: stash, explain: store.explanation.start, isExplaining: store.explanation.isWorking)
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
                    let all = changes.files + changes.untracked
                    ChangesBar(files: all.map(PullRequestFile.init(changed:)), layout: $layout)
                    Rectangle().fill(Theme.border).frame(height: 1)
                    if changes.isPatchTooLarge {
                        Text("This stash's diff is too large to show, so its files are listed without their changes.")
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(20)
                    } else if all.isEmpty {
                        Text("No file changes.")
                            .font(.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(20)
                    }
                    ForEach(Part.allCases.filter { !Self.files($0, in: changes).isEmpty }, id: \.self) { part in
                        // Headings only tell the parts apart.
                        if !changes.untracked.isEmpty {
                            WorkingChangesSectionHeading(title: part.rawValue, count: Self.files(part, in: changes).count)
                        }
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
        .task { await store.load() }
        .task(id: "\(store.changes != nil)|\(layout)|\(Part.allCases.map { toggled[$0]?.sorted() ?? [] })") {
            guard let changes = store.changes else { return }
            items = Dictionary(uniqueKeysWithValues: Part.allCases.map { part in
                (part, DiffItem.make(Self.files(part, in: changes), layout: layout, toggled: toggled[part] ?? []))
            })
        }
        .task(id: store.changes != nil) {
            guard let changes = store.changes else { return }
            for part in Part.allCases {
                await highlightDiff(Self.files(part, in: changes)) { syntax[part] = $0 }
            }
        }
        // A summary of a stash that's no longer shown would only keep the model busy.
        .onDisappear { store.explanation.cancel() }
    }

    static func files(_ part: Part, in changes: StashChanges) -> [PullRequestFile] {
        (part == .tracked ? changes.files : changes.untracked).map(PullRequestFile.init(changed:))
    }

    private func toggle(_ path: String, in part: Part) {
        if toggled[part, default: []].contains(path) {
            toggled[part]?.remove(path)
        } else {
            toggled[part, default: []].insert(path)
        }
    }
}

struct StashHeader: View {
    let stash: Stash
    var explain: (() -> Void)?
    var isExplaining = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(stash.message)
                    .font(Theme.heading(20))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PaneButtons()
            }
            HStack(spacing: 8) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    Pill(stash.name, systemImage: "tray.full", color: Theme.accentStrong)
                    if stash.hasUntrackedFiles {
                        Pill("Untracked files", systemImage: "plus.circle", color: Theme.info)
                    }
                }
                Spacer(minLength: 8)
                if let explain {
                    AdaptiveButtons {
                        Button("Explain", systemImage: "sparkles", action: explain)
                            .disabled(isExplaining)
                            .help("Summarize this stash with Apple Intelligence, on this Mac")
                    }
                    .buttonStyle(.glass)
                }
            }
            Text(Self.subtitle(stash))
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    /// "Stashed 2 hours ago, on 1a2b3c4".
    static func subtitle(_ stash: Stash) -> String {
        let when = "Stashed \(stash.date.formatted(.relative(presentation: .named)))"
        return stash.parents.first.map { "\(when), on \($0.prefix(7))" } ?? when
    }
}
