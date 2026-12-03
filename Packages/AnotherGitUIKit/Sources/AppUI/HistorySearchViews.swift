import AppState
import GitEngine
import SwiftUI

extension FocusedValues {
    /// Puts the keyboard in the shown repository's history search (M8), for Edit ▸ Search History… (⌘F).
    @Entry var searchHistory: SearchHistoryAction?
}

/// Equal for the same repository, so redrawing the view doesn't change the menu's value.
struct SearchHistoryAction: Equatable {
    let repository: String
    let focus: @MainActor () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.repository == rhs.repository
    }
}

/// The search above a repository's graph (M8). Words search commit messages, and qualifiers narrow the search; Return
/// runs it and Escape clears it. With Apple Intelligence, a question can be turned into a search first.
struct HistorySearchField: View {
    @Bindable var store: HistorySearchStore
    var isFocused: FocusState<Bool>.Binding

    static let prompt = "Words, author:, file:, after:, before:, change:"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.textTertiary)
                    .accessibilityHidden(true)
                TextField("Search History", text: $store.text, prompt: Text(Self.prompt))
                    .textFieldStyle(.plain)
                    .focused(isFocused)
                    .onSubmit { store.submit() }
                    .onKeyPress(.escape) {
                        guard store.query != nil || !store.text.isEmpty else { return .ignored }
                        store.clear()
                        return .handled
                    }
                    .help("Plain words search commit messages. author:, file: (a path or glob), after: and before: (dates), and change: (code added or removed, or /a regex/) narrow the search.")
                if store.isAsking || store.isSearching {
                    ProgressView().controlSize(.small)
                }
                if store.canAsk {
                    Button("Turn into a Search", systemImage: "sparkles") {
                        Task { await store.ask() }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.accentStrong)
                    .disabled(store.text.trimmingCharacters(in: .whitespaces).isEmpty || store.isAsking)
                    .help("Turn the question you typed into a search with Apple Intelligence on this Mac. It shows the search to check before it runs.")
                }
                if store.query != nil || !store.text.isEmpty {
                    Button("Clear Search", systemImage: "xmark.circle.fill") { store.clear() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.textTertiary)
                        .help("Clear the search and show the graph (Escape)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.surface, in: .rect(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isFocused.wrappedValue ? Theme.accent : Theme.border)
            }
            if let problem = store.askProblem {
                ProblemNote(message: problem, command: nil)
            }
        }
        // A content search reads the history's dates first; doing it now saves that time when it runs.
        .onChange(of: isFocused.wrappedValue) { _, focused in
            if focused {
                store.prepare()
            }
        }
    }
}

/// The commits a history search found, newest first, as rows like the graph's without its lines (M8).
struct HistorySearchResults: View {
    let search: HistorySearchStore
    @Binding var selection: Commit.ID?
    let showInGraph: (Commit.ID) -> Void
    @FocusState private var isListFocused: Bool
    @Environment(\.autolinks) private var autolinks

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Self.status(search))
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .accessibilityAddTraits(.updatesFrequently)
            if let error = search.error {
                ProblemNote(message: error, command: nil)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if search.results.isEmpty, !search.isSearching {
                Text("No commits match")
                    .font(Theme.heading(18))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(search.results) { commit in
                                CommitRow(commit: commit)
                                    .padding(.horizontal, 16)
                                    .frame(height: GraphCell.rowHeight, alignment: .leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(commit.id == selection ? Theme.accent.opacity(0.12) : .clear)
                                    .accessibilityAddTraits(commit.id == selection ? [.isButton, .isSelected] : .isButton)
                                    .modifier(RowMenu(items: menuItems(for: commit)))
                                    .id(commit.id)
                                    .contentShape(.rect)
                                    .onTapGesture {
                                        selection = commit.id
                                        isListFocused = true
                                    }
                            }
                        }
                        .padding(.bottom, 8)
                    }
                    .focusable()
                    .focused($isListFocused)
                    .focusEffectDisabled()
                    .onKeyPress(.downArrow) { move(1, proxy) }
                    .onKeyPress(.upArrow) { move(-1, proxy) }
                    .modifier(ReopensDetail())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// "Searching… 3 of 8 parts", "12 commits", or that only the newest 1,000 show.
    static func status(_ search: HistorySearchStore) -> String {
        let count = search.results.count
        let found = count == 1 ? "1 commit" : "\(count.formatted()) commits"
        if search.isSearching {
            let parts = search.progress.map { " · \($0.done) of \($0.total) parts of the history searched" } ?? ""
            return count == 0 ? "Searching…\(parts)" : "\(found) so far\(parts)"
        }
        if search.isTruncated {
            return "The newest \(count.formatted()) commits that match. Add words or qualifiers to see older ones."
        }
        return found
    }

    private func menuItems(for commit: Commit) -> [RowMenuItem] {
        [RowMenuItem(title: "Show in Graph") { showInGraph(commit.id) }] + (autolinks?.menuItems(for: commit.subject) ?? [])
    }

    private func move(_ offset: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let results = search.results
        guard !results.isEmpty else { return .ignored }
        let index = results.firstIndex { $0.id == selection } ?? (offset > 0 ? -1 : results.count)
        let next = results[min(max(index + offset, 0), results.count - 1)].id
        selection = next
        proxy.scrollTo(next)
        return .handled
    }
}
