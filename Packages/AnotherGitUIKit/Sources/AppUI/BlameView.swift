import AppKit
import AppState
import GitEngine
import GitHubAPI
import Highlight
import SwiftUI

/// What replaces the graph in a repository's window: a file's or some lines' history, a file's blame, or a comparison.
enum RepositoryDestination: Hashable {
    case history(HistoryScope)
    /// A file's blame, scrolled to `line` when there's one (M8).
    case blame(path: String, revision: String, line: Int? = nil)
    /// Two refs compared; nil for HEAD's branch and the default branch (M8).
    case compare(base: Ref?, head: Ref?)
}

/// A file's blame at a revision. Beside each block of lines: an age bar (GitHub's 10 steps, oldest faintest) and the
/// commit that last changed it; hovering over the gutter shows that commit and its pull request.
struct BlameView: View {
    @State private var store: BlameStore
    /// The line to scroll to and mark, from an editor's link (M8).
    let line: Int?
    let onClose: () -> Void
    @State private var tokens: [[SyntaxToken]] = []
    @State private var hasScrolled = false
    @Environment(\.openURL) private var openURL
    @Environment(\.editorOpener) private var editor

    init(store: BlameStore, line: Int? = nil, onClose: @escaping () -> Void) {
        _store = State(initialValue: store)
        self.line = line
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "person.text.rectangle")
                    .foregroundStyle(Theme.accentStrong)
                Text("Blame of")
                    .font(Theme.heading(16))
                    .foregroundStyle(Theme.text)
                Text(store.path)
                    .font(.callout.monospaced())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("at \(store.revision.prefix(7))")
                    .font(.callout.monospaced())
                    .foregroundStyle(Theme.textTertiary)
                if store.isBlaming {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                AgeLegend()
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
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        BlameLines(lines: store.lines, owners: store.owners, ages: store.ages, pullRequests: store.pullRequests, tokens: tokens, currentPath: store.path,
                                   marked: line) { openURL($0) }
                            .padding(.vertical, 8)
                    }
                    .environment(\.editorOpener, editor.flatMap { $0.canOpen(store.path) ? $0 : nil })
                    // Once the file is read, its line is in the list to scroll to.
                    .onChange(of: store.lines.count, initial: true) { _, count in
                        guard let line, !hasScrolled, line <= count else { return }
                        hasScrolled = true
                        proxy.scrollTo(line - 1, anchor: .center)
                    }
                }
            }
        }
        .background(Theme.canvas)
        .task { await store.load() }
        .task(id: store.lines.count) {
            guard let language = SyntaxLanguage(path: store.path), !store.lines.isEmpty else { return }
            tokens = await SyntaxHighlighter.shared.highlight(store.lines.joined(separator: "\n"), as: language)
        }
    }
}

/// The lines of a blame, lazily, so a file of thousands of lines scrolls smoothly. Local and GitHub blames share it.
struct BlameLines: View {
    let lines: [String]
    /// By line index from 0; nil until known.
    let owners: [BlameRun?]
    let ages: [String: Int]
    let pullRequests: [String: CommitPullRequest]
    let tokens: [[SyntaxToken]]
    let currentPath: String
    /// A line marked as the one asked for, from 1.
    var marked: Int?
    let openURL: (URL) -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                let owner = index < owners.count ? owners[index] : nil
                let above = index > 0 && index - 1 < owners.count ? owners[index - 1] : nil
                let startsBlock = index == 0 || owner?.commit.id != above?.commit.id
                BlameLineRow(
                    number: index + 1,
                    text: lines[index],
                    tokens: index < tokens.count ? tokens[index] : nil,
                    owner: owner,
                    startsBlock: startsBlock,
                    age: owner.flatMap { ages[$0.commit.id] },
                    pullRequest: owner.flatMap { pullRequests[$0.commit.id] },
                    currentPath: currentPath,
                    isMarked: marked == index + 1,
                    openURL: openURL
                )
            }
        }
    }
}

struct BlameLineRow: View {
    static let gutterWidth: CGFloat = 260

    let number: Int
    let text: String
    let tokens: [SyntaxToken]?
    let owner: BlameRun?
    let startsBlock: Bool
    let age: Int?
    let pullRequest: CommitPullRequest?
    let currentPath: String
    var isMarked = false
    let openURL: (URL) -> Void
    @Environment(\.editorOpener) private var editor

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            gutter
                .frame(width: Self.gutterWidth, alignment: .leading)
                .padding(.leading, 12)
                .padding(.trailing, 8)
                .contentShape(.rect)
                .help(tooltip)
                .contextMenu {
                    if let pullRequest {
                        Button("Open Pull Request \(Self.number(pullRequest))") { openURL(pullRequest.url) }
                    }
                    if let owner {
                        Button("Copy Commit ID") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(owner.commit.id, forType: .string)
                        }
                    }
                    if let editor {
                        Button(editor.title(line: number)) { editor.open(currentPath, line: number) }
                    }
                }
            LineNumber(number: number)
            Text(DiffText.styled(text, tokens: tokens))
                .font(Theme.code)
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 1)
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The age bar and the line between blocks take the row's full height, even when the code wraps.
        .background(alignment: .leading) {
            (age.map(Self.color) ?? Theme.border.opacity(0.5)).frame(width: 4)
        }
        // A style background fills the safe area, which would spread it under the sidebar.
        .background(isMarked ? Theme.accent.opacity(0.12) : .clear, ignoresSafeAreaEdges: [])
        .overlay(alignment: .top) {
            if startsBlock, number > 1 {
                Rectangle().fill(Theme.border).frame(height: 1)
            }
        }
        // One element per line for VoiceOver: the code, then who changed it and when; the menu's items as actions.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Line \(number): \(text.trimmingCharacters(in: .whitespaces).isEmpty ? "blank" : text)")
        .accessibilityValue(tooltip.replacingOccurrences(of: "\n", with: ", "))
        .accessibilityActions {
            if let pullRequest {
                Button("Open Pull Request \(Self.number(pullRequest))") { openURL(pullRequest.url) }
            }
            if let owner {
                Button("Copy Commit ID") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(owner.commit.id, forType: .string)
                }
            }
            if let editor {
                Button(editor.title(line: number)) { editor.open(currentPath, line: number) }
            }
        }
    }

    @ViewBuilder private var gutter: some View {
        if startsBlock, let owner {
            HStack(spacing: 6) {
                AutolinkedText(text: owner.commit.summary)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let pullRequest {
                    Text(verbatim: Self.number(pullRequest))
                        .foregroundStyle(Theme.info)
                }
                Text(owner.commit.authorDate.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
            .font(.caption)
            .padding(.vertical, 2)
        } else {
            Color.clear.frame(height: 1)
        }
    }

    private var tooltip: String {
        guard let owner else { return "" }
        var lines = [
            owner.commit.summary,
            "\(owner.commit.authorName) · \(owner.commit.authorDate.formatted(date: .abbreviated, time: .shortened)) · \(owner.commit.id.prefix(7))",
        ]
        if let pullRequest {
            lines.append("#\(pullRequest.number) \(pullRequest.title)")
        }
        if owner.path != currentPath {
            lines.append("Written in \(owner.path)")
        }
        return lines.joined(separator: "\n")
    }

    /// "#3335". A `String`, so text shows it as it is: an `Int` in a localized string is grouped for the locale ("#3,335").
    nonisolated static func number(_ pullRequest: CommitPullRequest) -> String {
        "#\(pullRequest.number)"
    }

    /// Age 1 (oldest) is faint and age 10 (newest) is the full accent, as on GitHub.
    static func color(_ age: Int) -> Color {
        Theme.accent.opacity(0.12 + 0.088 * Double(min(max(age, 1), 10) - 1))
    }
}

/// "Older" to "Newer" in the ten age colors.
struct AgeLegend: View {
    var body: some View {
        HStack(spacing: 4) {
            Text("Older")
            HStack(spacing: 1) {
                ForEach(1...10, id: \.self) { age in
                    BlameLineRow.color(age).frame(width: 6, height: 10)
                }
            }
            Text("Newer")
        }
        .font(.caption)
        .foregroundStyle(Theme.textTertiary)
        .accessibilityHidden(true)
    }
}
