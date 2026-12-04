import AppState
import GitHubAPI
import SwiftUI

/// The ⌘K palette: a glass panel that floats over the window's content. Typing ranks the inbox's pull requests,
/// the linked repositories and the commands; ↑ and ↓ move, Return opens, Esc closes.
struct CommandPaletteView: View {
    let store: CommandPaletteStore
    let onChoose: (PaletteItem) -> Void
    let onDismiss: () -> Void
    @FocusState private var isSearchFocused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    static let width: CGFloat = 620
    private static let radius: CGFloat = 18

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .accessibilityHidden(true)
                TextField(Self.prompt(store.repositoryName), text: $store.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.text)
                    .focused($isSearchFocused)
                    .onSubmit(chooseSelection)
                    .onKeyPress(.downArrow) { store.moveSelection(by: 1); return .handled }
                    .onKeyPress(.upArrow) { store.moveSelection(by: -1); return .handled }
                    .onKeyPress(.escape) { onDismiss(); return .handled }
                    .accessibilityLabel(Self.prompt(store.repositoryName))
            }
            .padding(.horizontal, 18)
            .frame(height: 54)
            Rectangle().fill(Theme.border).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    PaletteResults(results: store.results, selection: store.selection, onChoose: choose)
                }
                .frame(height: PaletteResults.height(for: store.results.count))
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: store.selection) { _, id in
                    if let id {
                        proxy.scrollTo(id)
                    }
                }
            }
            PaletteFooter()
        }
        .frame(width: Self.width)
        .background(reduceTransparency ? Theme.surface : .clear, in: .rect(cornerRadius: Self.radius, style: .continuous))
        .glassEffect(reduceTransparency ? .identity : .regular, in: .rect(cornerRadius: Self.radius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 22, y: 10)
        .onAppear { isSearchFocused = true }
    }

    /// In a repository it also finds its branches, tags, commits and files (M8).
    static func prompt(_ repositoryName: String?) -> String {
        repositoryName == nil ? "Search pull requests, repositories and commands" : "Search branches, tags, commits, files, pull requests and commands"
    }

    /// Return: the selected result of the query as typed, finishing a ranking still under way (M8).
    private func chooseSelection() {
        if let item = store.choose() {
            onChoose(item)
        }
    }

    private func choose(_ id: PaletteItem.ID?) {
        if let item = store.choose(id) {
            onChoose(item)
        }
    }
}

/// The ranked rows, or a note when nothing matches. Rows have one fixed height, so the list's height is known.
struct PaletteResults: View {
    let results: [PaletteResult]
    let selection: PaletteItem.ID?
    let onChoose: (PaletteItem.ID) -> Void

    static let rowHeight: CGFloat = 48
    static let padding: CGFloat = 8

    /// Up to seven and a half rows, so a cut-off row shows that the list scrolls.
    static func height(for count: Int) -> CGFloat {
        min(max(CGFloat(count), 1), 7.5) * rowHeight + padding * 2
    }

    var body: some View {
        LazyVStack(spacing: 0) {
            if results.isEmpty {
                Text("No matches")
                    .font(.callout)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity, minHeight: Self.rowHeight)
            }
            ForEach(results) { result in
                PaletteRow(result: result, isSelected: result.id == selection)
                    .id(result.id)
                    .onTapGesture { onChoose(result.id) }
                    .accessibilityAction { onChoose(result.id) }
            }
        }
        .padding(Self.padding)
    }
}

struct PaletteRow: View {
    let result: PaletteResult
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSelected ? Theme.accentStrong : Theme.textSecondary)
                .frame(width: 28, height: 28)
                .background(Theme.sunken, in: .rect(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.highlighted(result.item.title, result.titleMatches))
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.text)
                Text(Self.highlighted(result.item.subtitle, result.subtitleMatches))
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 10)
        .frame(height: PaletteResults.rowHeight)
        .background(isSelected ? Theme.accent.opacity(0.14) : .clear, in: .rect(cornerRadius: 10, style: .continuous))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var trailing: some View {
        if result.isRecent {
            Image(systemName: "clock")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
                .help("Recent")
                .accessibilityLabel("Recent")
        }
        switch result.item.action {
        case .pullRequest(_, let section):
            Text(section.title)
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
        case .repository:
            Text("Repository")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
        case .command(let command):
            if let shortcut = command.shortcut {
                Self.shortcut(shortcut)
            }
        case .git(_, let target):
            if let shortcut = target.shortcut {
                Self.shortcut(shortcut)
            } else if let kind = Self.kind(target) {
                Text(kind)
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private static func shortcut(_ keys: String) -> some View {
        Text(keys)
            .font(.caption.monospaced())
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.sunken, in: .capsule)
    }

    /// What a repository item is, at the row's end.
    static func kind(_ target: RepositoryPaletteTarget) -> String? {
        switch target {
        case .branch(let ref): ref.kind == .remoteBranch ? "Remote branch" : "Branch"
        case .tag: "Tag"
        case .commit: "Commit"
        case .file: "File"
        case .blame: "Blame"
        case .lineHistory: "Line history"
        case .jumpToHead, .searchHistory: nil
        }
    }

    private var icon: String {
        switch result.item.action {
        case .pullRequest: "arrow.triangle.pull"
        case .repository(let repository): repository.isBare ? "shippingbox" : "folder"
        case .command(let command):
            switch command {
            case .showUpNext: UpNextView.systemImage
            case .showSection(let section): section.systemImage
            case .addRepository: "plus"
            case .refresh: "arrow.clockwise"
            case .setup: "checklist"
            case .settings: "gearshape"
            case .switchAccount: "person.crop.circle"
            }
        case .git(_, let target):
            switch target {
            case .branch(let ref): ref.kind == .remoteBranch ? "cloud" : "arrow.triangle.branch"
            case .tag: "tag"
            case .commit: "smallcircle.filled.circle"
            case .file: "doc.text"
            case .blame: "person.text.rectangle"
            case .lineHistory: "text.line.first.and.arrowtriangle.forward"
            case .jumpToHead: "arrow.down.to.line"
            case .searchHistory: "magnifyingglass"
            }
        }
    }

    /// The text with its matched characters in the accent color.
    static func highlighted(_ text: String, _ offsets: [Int]) -> AttributedString {
        var attributed = AttributedString(text)
        guard !offsets.isEmpty else { return attributed }
        let matched = Set(offsets)
        var index = attributed.startIndex
        var offset = 0
        while index < attributed.endIndex {
            let next = attributed.characters.index(after: index)
            if matched.contains(offset) {
                attributed[index..<next].foregroundColor = Theme.accentStrong
                attributed[index..<next].inlinePresentationIntent = .stronglyEmphasized
            }
            index = next
            offset += 1
        }
        return attributed
    }
}

struct PaletteFooter: View {
    var body: some View {
        HStack(spacing: 16) {
            Label("Move", systemImage: "arrow.up.arrow.down")
            Label("Open", systemImage: "return")
            Label("Close", systemImage: "escape")
            Spacer()
        }
        .labelStyle(PaletteHintLabelStyle())
        .font(.caption)
        .foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, 18)
        .frame(height: 32)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }
}

private struct PaletteHintLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(Theme.textSecondary)
            configuration.title
        }
    }
}
