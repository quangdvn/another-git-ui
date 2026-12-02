import AppState
import Diff
import GitHubAPI
import Highlight
import SwiftUI

enum DiffLayout: String, CaseIterable {
    case unified
    case split
}

/// One row of the flattened diff, so a single lazy stack virtualizes the whole pull request.
enum DiffItem: Identifiable {
    case file(PullRequestFile, isCollapsed: Bool)
    case hunk(file: String, DiffHunk)
    case line(file: String, DiffLine)
    case split(file: String, SplitRow)
    case unavailable(PullRequestFile)
    case thread(file: String, PullRequestDetail.ReviewThread)
    case composer(ComposerTarget, lineText: String)

    var id: String {
        switch self {
        case .file(let file, _): "f:\(file.path)"
        case .hunk(let path, let hunk): "h:\(path):\(hunk.id)"
        case .line(let path, let line): "l:\(path):\(line.id)"
        case .split(let path, let row): "s:\(path):\(row.id)"
        case .unavailable(let file): "u:\(file.path)"
        case .thread(_, let thread): "t:\(thread.id)"
        case .composer(let target, _): "c:\(target.path):\(target.lineID):\(target.side)"
        }
    }

    /// Files longer than this start collapsed, so huge generated files don't swamp the list.
    static let collapseThreshold = 400

    /// Threads go right after the line they're on (`LEFT` threads by old line number, `RIGHT` by new);
    /// threads whose line isn't in the diff, such as outdated ones, go at the end of their file.
    static func make(
        _ files: [PullRequestFile],
        layout: DiffLayout,
        toggled: Set<String>,
        threads: [PullRequestDetail.ReviewThread] = [],
        composer: ComposerTarget? = nil
    ) -> [DiffItem] {
        let threadsByFile = Dictionary(grouping: threads, by: \.path)
        var items: [DiffItem] = []
        for file in files {
            let lineCount = file.hunks?.reduce(0) { $0 + $1.lines.count } ?? 0
            let collapsed = (lineCount > collapseThreshold) != toggled.contains(file.path)
            items.append(.file(file, isCollapsed: collapsed))
            guard !collapsed else { continue }
            let fileThreads = threadsByFile[file.path] ?? []
            var placed: Set<String> = []
            func threads(on line: DiffLine?) -> [DiffItem] {
                guard let line else { return [] }
                let matches = fileThreads.filter { thread in
                    guard !placed.contains(thread.id), let number = thread.line else { return false }
                    return thread.side == "LEFT"
                        ? line.kind != .addition && line.oldLine == number
                        : line.kind != .deletion && line.newLine == number
                }
                placed.formUnion(matches.map(\.id))
                return matches.map { .thread(file: file.path, $0) }
            }
            func composerItem(on line: DiffLine?, side: String) -> [DiffItem] {
                guard let line, let composer, composer.path == file.path, composer.lineID == line.id, composer.side == side else { return [] }
                return [.composer(composer, lineText: line.text)]
            }
            if let hunks = file.hunks {
                for hunk in hunks {
                    items.append(.hunk(file: file.path, hunk))
                    switch layout {
                    case .unified:
                        for line in hunk.lines {
                            items.append(.line(file: file.path, line))
                            items += threads(on: line)
                            items += composerItem(on: line, side: line.kind == .deletion ? "LEFT" : "RIGHT")
                        }
                    case .split:
                        for row in UnifiedDiff.splitRows(hunk) {
                            items.append(.split(file: file.path, row))
                            items += threads(on: row.left) + threads(on: row.right)
                            items += composerItem(on: row.left, side: "LEFT") + composerItem(on: row.right, side: "RIGHT")
                        }
                    }
                }
            } else {
                items.append(.unavailable(file))
            }
            items += fileThreads.filter { !placed.contains($0.id) }.map { .thread(file: file.path, $0) }
        }
        return items
    }
}

/// The Files tab: every changed file's diff, unified or side by side.
struct PullRequestFilesView: View {
    let store: PullRequestStore
    @AppStorage("diffLayout") private var layout: DiffLayout = .unified
    @State private var toggled: Set<String> = []
    @State private var composer: ComposerTarget?
    @State private var items: [DiffItem] = []
    /// Syntax tokens by file path, then by `DiffLine.id`.
    @State private var syntax: [String: [Int: [SyntaxToken]]] = [:]
    /// A file's history or blame from GitHub, shown in a sheet.
    @State private var remote: RemoteFileRequest?
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let files = store.files {
                    Text(files.count == 1 ? "1 file" : "\(files.count) files")
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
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
            ReviewBar(store: store)
            Rectangle().fill(Theme.border).frame(height: 1)
            if let error = store.filesError {
                ProblemNote(message: error, command: nil).padding(20)
            } else if store.files == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    DiffRows(
                        items: items,
                        layout: layout,
                        toggle: toggle,
                        openOnGitHub: { openURL(store.summary.url.appending(path: "files")) },
                        viewed: { store.isViewed($0) },
                        setViewed: { path, viewed in Task { await store.setViewed(path, viewed) } },
                        onComment: { composer = $0 },
                        syntax: syntax,
                        onHistory: store.detail.map { detail in { request in remote = RemoteFileRequest(request, head: detail.headOid) } },
                        offersLineHistory: false,
                        thread: { ReviewThreadView(thread: $0, store: store) },
                        composer: { target, lineText in
                            CommentComposer(target: target, lineText: lineText, store: store) { composer = nil }
                        }
                    )
                    .padding(.bottom, 24)
                }
                if let error = store.actionError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(Theme.danger)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.danger.opacity(0.10))
                }
            }
        }
        .background(Theme.canvas)
        .sheet(item: $remote) { request in
            RemoteFileSheet(request: request, store: store)
        }
        .task { await store.loadFiles() }
        .task(id: itemsKey) {
            items = DiffItem.make(store.files ?? [], layout: layout, toggled: toggled, threads: store.detail?.threads ?? [], composer: composer)
        }
        .task(id: store.files?.count) {
            await highlightDiff(store.files ?? []) { syntax = $0 }
        }
    }

    /// Rebuild the rows when the files, layout, collapsed files or threads change.
    private var itemsKey: String {
        let threads = (store.detail?.threads ?? []).map { "\($0.id)\($0.isResolved)\($0.comments.count)" }.joined()
        let composer = composer.map { "\($0.path):\($0.lineID):\($0.side)" } ?? ""
        return "\(store.files?.count ?? -1)|\(layout)|\(toggled.sorted())|\(threads)|\(composer)"
    }

    private func toggle(_ path: String) {
        if toggled.contains(path) {
            toggled.remove(path)
        } else {
            toggled.insert(path)
        }
    }
}

/// Colors files in order on the highlighter actor and hands the tokens back every couple of thousand lines,
/// so the plain diff shows first.
@MainActor
func highlightDiff(_ files: [PullRequestFile], publish: ([String: [Int: [SyntaxToken]]]) -> Void) async {
    let started = ContinuousClock.now
    var result: [String: [Int: [SyntaxToken]]] = [:]
    var lines = 0
    var unpublished = 0
    for file in files {
        guard let hunks = file.hunks, let language = SyntaxLanguage(path: file.path) else { continue }
        let tokens = await SyntaxHighlighter.shared.highlight(hunks, as: language)
        guard !Task.isCancelled else { return }
        result[file.path] = tokens
        let count = hunks.reduce(0) { $0 + $1.lines.count }
        lines += count
        unpublished += count
        if unpublished >= 2_000 {
            publish(result)
            unpublished = 0
        }
    }
    publish(result)
    if !result.isEmpty {
        uiLog.notice("diff: highlighted files=\(result.count, privacy: .public) lines=\(lines, privacy: .public) in \(Int((ContinuousClock.now - started) / .milliseconds(1)), privacy: .public) ms")
    }
}

/// A history or blame to open from a diff's context menu.
enum HistoryRequest {
    case file(String)
    case blame(String)
    case hunk(String, DiffHunk)
    case line(String, DiffLine)
}

struct DiffRows<ThreadContent: View, ComposerContent: View>: View {
    let items: [DiffItem]
    let layout: DiffLayout
    let toggle: (String) -> Void
    /// Nil hides "Open on GitHub" beside files whose diff isn't shown.
    let openOnGitHub: (() -> Void)?
    var viewed: (String) -> Bool? = { _ in nil }
    var setViewed: (String, Bool) -> Void = { _, _ in }
    /// Nil hides the "+" buttons (snapshots, or no write access).
    var onComment: ((ComposerTarget) -> Void)?
    /// Syntax tokens by file path, then by `DiffLine.id`; lines without any stay plain.
    var syntax: [String: [Int: [SyntaxToken]]] = [:]
    /// Nil leaves out the "Show … History" and "Blame" items.
    var onHistory: ((HistoryRequest) -> Void)?
    /// GitHub has no line-range history, so a pull request's diff offers only the file items.
    var offersLineHistory = true
    @ViewBuilder let thread: (PullRequestDetail.ReviewThread) -> ThreadContent
    @ViewBuilder let composer: (ComposerTarget, String) -> ComposerContent

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                switch item {
                case .file(let file, let isCollapsed):
                    FileHeaderRow(file: file, isCollapsed: isCollapsed, isViewed: viewed(file.path), setViewed: { setViewed(file.path, $0) }) {
                        toggle(file.path)
                    }
                    .modifier(HistoryMenu(items: [("Show File History", .file(file.path)), ("Blame File", .blame(file.path))], onHistory: onHistory))
                case .thread(_, let reviewThread):
                    thread(reviewThread)
                case .composer(let target, let lineText):
                    composer(target, lineText)
                case .hunk(let path, let hunk):
                    Text(hunk.header)
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.info)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.info.opacity(0.08))
                        .modifier(HistoryMenu(items: offersLineHistory ? [("Show History of These Lines", .hunk(path, hunk))] : [], onHistory: onHistory))
                case .line(let path, let line):
                    UnifiedLineRow(line: line, tokens: syntax[path]?[line.id], onComment: commentAction(ComposerTarget.unified(path: path, line: line)))
                        .modifier(HistoryMenu(items: offersLineHistory ? [("Show History of This Line", .line(path, line))] : [], onHistory: onHistory))
                case .split(let path, let row):
                    // Both halves take the taller half's height when a line wraps.
                    HStack(spacing: 0) {
                        SplitHalf(line: row.left, side: .old, tokens: row.left.flatMap { syntax[path]?[$0.id] }, onComment: commentAction(row.left.flatMap { ComposerTarget(path: path, line: $0, side: "LEFT") }))
                            .modifier(HistoryMenu(items: offersLineHistory ? row.left.map { [("Show History of This Line", .line(path, $0))] } ?? [] : [], onHistory: onHistory))
                        Rectangle().fill(Theme.border).frame(width: 1)
                        SplitHalf(line: row.right, side: .new, tokens: row.right.flatMap { syntax[path]?[$0.id] }, onComment: commentAction(row.right.flatMap { ComposerTarget(path: path, line: $0, side: "RIGHT") }))
                            .modifier(HistoryMenu(items: offersLineHistory ? row.right.map { [("Show History of This Line", .line(path, $0))] } ?? [] : [], onHistory: onHistory))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                case .unavailable:
                    HStack(spacing: 10) {
                        Text("Binary file, or a diff too large to show.")
                            .foregroundStyle(Theme.textSecondary)
                        if let openOnGitHub {
                            Button("Open on GitHub", action: openOnGitHub)
                                .buttonStyle(.glass)
                        }
                    }
                    .padding(12)
                }
            }
        }
    }
}

extension DiffRows {
    func commentAction(_ target: ComposerTarget?) -> (() -> Void)? {
        guard let onComment, let target else { return nil }
        return { onComment(target) }
    }
}

/// Context menu items that open a history or a blame, when there's somewhere to show them.
struct HistoryMenu: ViewModifier {
    let items: [(title: String, request: HistoryRequest)]
    let onHistory: ((HistoryRequest) -> Void)?

    func body(content: Content) -> some View {
        if let onHistory, !items.isEmpty {
            content.contextMenu {
                ForEach(items.indices, id: \.self) { index in
                    Button(items[index].title) { onHistory(items[index].request) }
                }
            }
        } else {
            content
        }
    }
}

/// A small "+" in the gutter, shown while the pointer is over a line that can take a comment.
struct CommentButton: ViewModifier {
    let action: (() -> Void)?
    let offset: CGFloat
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .leading) {
                if let action, isHovering {
                    Button(action: action) {
                        Image(systemName: "plus")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 16, height: 16)
                            .background(Theme.accentStrong, in: .rect(cornerRadius: 4, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Comment on this line")
                    .padding(.leading, offset)
                }
            }
            .onHover { isHovering = $0 }
    }
}

struct FileHeaderRow: View {
    let file: PullRequestFile
    let isCollapsed: Bool
    /// Nil when GitHub didn't report it (files past the first 100); the checkbox is hidden then.
    let isViewed: Bool?
    let setViewed: (Bool) -> Void
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 12)
                ChangeTypeBadge(changeType: Self.changeType(file.status))
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.path)
                        .font(Theme.code)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.head)
                    if let previous = file.previousPath, previous != file.path {
                        Text("renamed from \(previous)")
                            .font(.caption)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text("+\(file.additions)").foregroundStyle(Theme.success)
                    Text("−\(file.deletions)").foregroundStyle(Theme.danger)
                }
                .font(.caption.monospacedDigit())
                if let isViewed {
                    Button { setViewed(!isViewed) } label: {
                        Label("Viewed", systemImage: isViewed ? "checkmark.square.fill" : "square")
                            .foregroundStyle(isViewed ? Theme.success : Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .help(isViewed ? "Mark as not viewed" : "Mark as viewed")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
            .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
        .padding(.top, 12)
    }

    /// REST file statuses mapped onto GraphQL's `PatchStatus`, which `ChangeTypeBadge` speaks.
    static func changeType(_ status: String) -> String {
        switch status {
        case "added": "ADDED"
        case "removed": "DELETED"
        case "renamed": "RENAMED"
        case "copied": "COPIED"
        default: "MODIFIED"
        }
    }
}

struct UnifiedLineRow: View {
    let line: DiffLine
    var tokens: [SyntaxToken]?
    var onComment: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            LineNumber(number: line.oldLine)
            LineNumber(number: line.newLine)
            DiffText(line: line, tokens: tokens)
        }
        // Backgrounds take the row's full height, so the gutters stay tinted when a long line wraps.
        .background(alignment: .leading) { line.kind.gutter.frame(width: LineNumber.width * 2) }
        .background(line.kind.background)
        .modifier(CommentButton(action: onComment, offset: LineNumber.width * 2 - 18))
        .modifier(SpokenDiffLine(line: line, onComment: onComment))
    }
}

/// VoiceOver reads a diff line as one element, such as "Added line 13: let x = 1", instead of its numbers, marker
/// and text one by one. Commenting stays available as an action.
struct SpokenDiffLine: ViewModifier {
    let line: DiffLine?
    let onComment: (() -> Void)?

    func body(content: Content) -> some View {
        if let line {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.label(line))
                .accessibilityActions {
                    if let onComment {
                        Button("Comment on this line", action: onComment)
                    }
                }
        } else {
            content.accessibilityHidden(true)
        }
    }

    nonisolated static func label(_ line: DiffLine) -> String {
        let text = line.text.trimmingCharacters(in: .whitespaces).isEmpty ? "blank" : line.text
        return switch line.kind {
        case .addition: "Added line \(line.newLine ?? 0): \(text)"
        case .deletion: "Removed line \(line.oldLine ?? 0): \(text)"
        case .context: "Line \(line.newLine ?? line.oldLine ?? 0): \(text)"
        }
    }
}

struct SplitHalf: View {
    enum Side { case old, new }

    let line: DiffLine?
    let side: Side
    var tokens: [SyntaxToken]?
    var onComment: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if let line {
                LineNumber(number: side == .old ? line.oldLine : line.newLine)
                DiffText(line: line, tokens: tokens)
            } else {
                Color.clear.frame(maxWidth: .infinity, minHeight: 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .leading) { line?.kind.gutter.frame(width: LineNumber.width) }
        .background(line.map { $0.kind.background } ?? Theme.sunken.opacity(0.5))
        .modifier(CommentButton(action: onComment, offset: LineNumber.width - 18))
        .modifier(SpokenDiffLine(line: line, onComment: onComment))
    }
}

struct LineNumber: View {
    static let width: CGFloat = 48

    let number: Int?

    var body: some View {
        Text(number.map(String.init) ?? "")
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.textTertiary)
            .padding(.trailing, 6)
            .padding(.vertical, 1)
            .frame(width: Self.width, alignment: .trailing)
    }
}

struct DiffText: View {
    let line: DiffLine
    var tokens: [SyntaxToken]?

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(line.kind.marker)
                .foregroundStyle(line.kind.markerColor)
                .frame(width: 16)
            Text(Self.styled(line.text, tokens: tokens))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if line.hasNoNewline {
                Image(systemName: "nosign")
                    .font(.caption2)
                    .foregroundStyle(Theme.danger)
                    .padding(.leading, 4)
                    .help("No newline at end of file")
            }
        }
        .font(Theme.code)
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The line in its syntax colors. Tabs become four spaces after the token offsets are applied.
    static func styled(_ text: String, tokens: [SyntaxToken]?) -> AttributedString {
        guard !text.isEmpty else { return AttributedString(" ") }
        guard let tokens, !tokens.isEmpty else { return AttributedString(text.replacingOccurrences(of: "\t", with: "    ")) }
        let utf16 = text.utf16
        var result = AttributedString()
        var index = utf16.startIndex
        var offset = 0
        func append(upTo end: Int, _ kind: SyntaxToken.Kind?) {
            guard end > offset, let next = utf16.index(index, offsetBy: end - offset, limitedBy: utf16.endIndex) else { return }
            var part = AttributedString(String(text[index..<next]).replacingOccurrences(of: "\t", with: "    "))
            if let kind {
                part.foregroundColor = kind.color
                if kind == .comment {
                    part.font = Theme.code.italic()
                }
            }
            result += part
            index = next
            offset = end
        }
        for token in tokens {
            append(upTo: token.range.lowerBound, nil)
            append(upTo: token.range.upperBound, token.kind)
        }
        append(upTo: utf16.count, nil)
        return result
    }
}

extension SyntaxToken.Kind {
    var color: Color {
        switch self {
        case .keyword: Theme.syntaxKeyword
        case .string: Theme.syntaxString
        case .comment: Theme.textTertiary
        case .number: Theme.syntaxNumber
        case .type: Theme.syntaxType
        case .function: Theme.syntaxFunction
        case .punctuation: Theme.textSecondary
        }
    }
}

extension DiffLine.Kind {
    var marker: String {
        switch self {
        case .addition: "+"
        case .deletion: "−"
        case .context: " "
        }
    }

    var markerColor: Color {
        switch self {
        case .addition: Theme.success
        case .deletion: Theme.danger
        case .context: Theme.textTertiary
        }
    }

    var background: Color {
        switch self {
        case .addition: Theme.success.opacity(0.12)
        case .deletion: Theme.danger.opacity(0.10)
        case .context: .clear
        }
    }

    var gutter: Color {
        switch self {
        case .addition: Theme.success.opacity(0.10)
        case .deletion: Theme.danger.opacity(0.08)
        case .context: Theme.sunken.opacity(0.6)
        }
    }
}
