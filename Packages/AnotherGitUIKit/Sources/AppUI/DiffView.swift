import AppState
import Diff
import GitHubAPI
import Highlight
import SwiftUI

enum DiffLayout: String, CaseIterable {
    case unified
    case split
}

/// The order of a pull request's files: GitHub's, by path, or the order to review them in (M9).
enum FileOrder: String {
    case path
    case review
}

/// One row of the flattened diff, so a single lazy stack virtualizes the whole pull request.
enum DiffItem: Identifiable {
    case file(PullRequestFile, isCollapsed: Bool)
    case hunk(file: String, DiffHunk)
    /// Lines drawn as one selectable text (BF-02).
    case segment(file: String, DiffSegment)
    case unavailable(PullRequestFile)
    case thread(file: String, PullRequestDetail.ReviewThread)
    case composer(ComposerTarget, lineText: String)

    var id: String {
        switch self {
        case .file(let file, _): "f:\(file.path)"
        case .hunk(let path, let hunk): "h:\(path):\(hunk.id)"
        case .segment(let path, let segment): "g:\(path):\(segment.id)"
        case .unavailable(let file): "u:\(file.path)"
        case .thread(_, let thread): "t:\(thread.id)"
        case .composer(let target, _): "c:\(target.path):\(target.lineID):\(target.side)"
        }
    }

    /// Files longer than this start collapsed, so huge generated files don't swamp the list.
    static let collapseThreshold = 400

    /// Threads go right after the line they're on (`LEFT` threads by old line number, `RIGHT` by new), ending the
    /// segment there; threads whose line isn't in the diff, such as outdated ones, go at the end of their file.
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
                    let words = UnifiedDiff.wordChanges(in: hunk)
                    var segment = DiffSegment(layout: layout, words: words)
                    func close() {
                        if segment.count > 0 {
                            items.append(.segment(file: file.path, segment))
                            segment = DiffSegment(layout: layout, words: words)
                        }
                    }
                    switch layout {
                    case .unified:
                        for line in hunk.lines {
                            segment.lines.append(line)
                            let inline = threads(on: line) + composerItem(on: line, side: line.kind == .deletion ? "LEFT" : "RIGHT")
                            if !inline.isEmpty || segment.count == DiffSegment.maxRows {
                                close()
                            }
                            items += inline
                        }
                    case .split:
                        for row in UnifiedDiff.splitRows(hunk) {
                            segment.pairs.append(row)
                            let inline = threads(on: row.left) + threads(on: row.right)
                                + composerItem(on: row.left, side: "LEFT") + composerItem(on: row.right, side: "RIGHT")
                            if !inline.isEmpty || segment.count == DiffSegment.maxRows {
                                close()
                            }
                            items += inline
                        }
                    }
                    close()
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
    /// What changed since the viewer's last review, instead of all the changes (M9).
    @State private var showsSinceReview = false
    @AppStorage("diffOrder") private var order: FileOrder = .path
    /// The files' paths in review order and why each is there, with what they were put in order from. Folding a file
    /// or opening a comment box doesn't sort them again: 3,000 files took 21 ms in a Release build, and the pull
    /// request's own .gitattributes can make it slower, so it's done off the main actor.
    @State private var reviewOrder: (key: Int, paths: [String], reasons: [String: String])?
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let files = shownFiles {
                    Text(fileCount(files))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Picker("Order", selection: $order) {
                    Text("By path").tag(FileOrder.path)
                    Text("Review order").tag(FileOrder.review)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .help("Review order puts code first, the most changed first, then tests, then generated files, vendored code and lockfiles")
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
            if store.reviewedCommit != nil {
                SinceReviewBar(store: store, showsSinceReview: $showsSinceReview)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }
            ReviewBar(store: store)
            Rectangle().fill(Theme.border).frame(height: 1)
            if let error = store.filesError {
                ProblemNote(message: error, command: nil).padding(20)
            } else if shownFiles == nil {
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
                        commentsOnNewSideOnly: isSinceReview,
                        syntax: syntax,
                        reasons: order == .review ? reviewOrder?.reasons ?? [:] : [:],
                        sentences: store.explanation.fileSentences,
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
        .task(id: "\(showsSinceReview)|\(store.reviewedCommit ?? "")|\(store.detail?.headOid ?? "")") {
            if showsSinceReview {
                await store.loadSinceReview()
            }
        }
        .onChange(of: showsSinceReview) {
            composer = nil
        }
        .task(id: "\(order)|\(store.detail?.headOid ?? "")") {
            if order == .review {
                await store.loadReviewOrder()
            }
        }
        .task(id: itemsKey) {
            // In "Since my review" the old side is the reviewed commit, so threads on the base's side don't belong there.
            let threads = (store.detail?.threads ?? []).filter { !isSinceReview || $0.side == "RIGHT" }
            var files = shownFiles ?? []
            if order == .review {
                var hasher = Hasher()
                for file in files {
                    hasher.combine(file.path)
                    hasher.combine(file.previousPath)
                    hasher.combine(file.additions + file.deletions)
                }
                hasher.combine(store.reviewOrderKey)
                let key = hasher.finalize()
                if reviewOrder?.key != key {
                    guard let entries = await ReviewOrder.ordered(
                        files, attributes: store.gitAttributes, openPullRequests: store.openPullRequests, excluding: store.summary.number
                    ), !Task.isCancelled else { return }
                    let reasons = Dictionary(entries.compactMap { entry in entry.reason.map { (entry.file.path, $0) } }) { first, _ in first }
                    reviewOrder = (key, entries.map(\.file.path), reasons)
                }
                let byPath = Dictionary(files.map { ($0.path, $0) }) { first, _ in first }
                files = (reviewOrder?.paths ?? []).compactMap { byPath[$0] }
            }
            items = DiffItem.make(files, layout: layout, toggled: toggled, threads: threads, composer: composer)
        }
        .task(id: "\(isSinceReview)|\(shownFiles?.count ?? -1)") {
            syntax = [:]
            await highlightDiff(shownFiles ?? []) { syntax = $0 }
        }
    }

    /// The files whose diffs show: all of them, or those changed since the viewer's review. Nil while they're read.
    private var shownFiles: [PullRequestFile]? {
        guard showsSinceReview, store.reviewedCommit != nil else { return store.files }
        switch store.changesSinceReview {
        case .files(let files, _): return files
        case .unavailable: return store.files
        case nil: return store.sinceReviewError == nil ? nil : store.files
        }
    }

    private var isSinceReview: Bool {
        guard showsSinceReview, store.reviewedCommit != nil, case .files = store.changesSinceReview else { return false }
        return true
    }

    private func fileCount(_ files: [PullRequestFile]) -> String {
        let count = files.count == 1 ? "1 file" : "\(files.count) files"
        return isSinceReview ? "\(count) since your review" : count
    }

    /// Rebuild the rows when the files, layout, collapsed files or threads change.
    private var itemsKey: String {
        let threads = (store.detail?.threads ?? []).map { "\($0.id)\($0.isResolved)\($0.comments.count)" }.joined()
        let composer = composer.map { "\($0.path):\($0.lineID):\($0.side)" } ?? ""
        let order = order == .review ? "review|\(store.reviewOrderKey)" : "path"
        return "\(isSinceReview)|\(shownFiles?.count ?? -1)|\(order)|\(layout)|\(toggled.sorted())|\(threads)|\(composer)"
    }

    private func toggle(_ path: String) {
        if toggled.contains(path) {
            toggled.remove(path)
        } else {
            toggled.insert(path)
        }
    }
}

/// The switch between all the changes and those since the viewer's last review, and what it can't show (M9).
struct SinceReviewBar: View {
    let store: PullRequestStore
    @Binding var showsSinceReview: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Picker("Changes", selection: $showsSinceReview) {
                    Text("All changes").tag(false)
                    Text("Since my review").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help(help)
                if showsSinceReview, store.isLoadingSinceReview {
                    ProgressView().controlSize(.small)
                }
                Spacer(minLength: 0)
            }
            // A line limit, not a fixed size: wrapped at the narrowest width, the note would set the window's minimum
            // height (skill swift-app-conventions).
            if showsSinceReview, !store.isLoadingSinceReview, let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(3)
                    .help(note)
            }
        }
    }

    private var help: String {
        guard let reviewedAt = store.reviewedAt else { return "Show only what changed since your last review" }
        return "Show only what changed since your last review, \(reviewedAt.formatted(.relative(presentation: .named)))"
    }

    /// Why it shows what it shows, when that needs saying.
    private var note: String? {
        if let error = store.sinceReviewError, store.changesSinceReview == nil {
            return "\(error) Showing all changes."
        }
        switch store.changesSinceReview {
        case .files(_, baseMerged: true):
            return "\(store.detail?.baseRef ?? "The base") was merged in since your review, so its own changes to these files show too."
        case .unavailable(.rewritten):
            return "The branch was rewritten since your review, so what changed since can't be told apart. Showing all changes."
        case .unavailable(.tooManyFiles):
            return "Too many files changed since your review to tell them apart. Showing all changes."
        case .unavailable(.tooManyCommits):
            return "GitHub lists only the newest 250 of this pull request's commits, so what changed since your review can't be told apart. Showing all changes."
        case .files, nil:
            return nil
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
    /// Comments only on the new side: in "Since my review" the old side is the reviewed commit, which a GitHub
    /// comment can't point at (M9).
    var commentsOnNewSideOnly = false
    /// Syntax tokens by file path, then by `DiffLine.id`; lines without any stay plain.
    var syntax: [String: [Int: [SyntaxToken]]] = [:]
    /// Why each file is where it is, by path, in a pull request's review order (M9).
    var reasons: [String: String] = [:]
    /// What Explain says each file's changes do, by path (M9 step 6).
    var sentences: [String: String] = [:]
    /// Nil leaves out the "Show … History" and "Blame" items.
    var onHistory: ((HistoryRequest) -> Void)?
    /// GitHub has no line-range history, so a pull request's diff offers only the file items.
    var offersLineHistory = true
    @ViewBuilder let thread: (PullRequestDetail.ReviewThread) -> ThreadContent
    @ViewBuilder let composer: (ComposerTarget, String) -> ComposerContent

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            rows
        }
    }

    /// The rows without their stack, for a view that shows several diffs in one lazy stack (M7's working changes): a
    /// lazy stack nested in another has an empty frame for accessibility while it's out of view.
    var rows: some View {
        ForEach(items) { item in
            switch item {
            case .file(let file, let isCollapsed):
                FileHeaderRow(
                    file: file, isCollapsed: isCollapsed, reason: reasons[file.path], sentence: sentences[file.path], isViewed: viewed(file.path),
                    setViewed: { setViewed(file.path, $0) }
                ) {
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
            case .segment(let path, let segment):
                DiffSegmentRows(
                    path: path, segment: segment, tokens: syntax[path] ?? [:],
                    onComment: onComment, commentsOnNewSideOnly: commentsOnNewSideOnly, onHistory: onHistory,
                    offersLineHistory: offersLineHistory
                )
            case .unavailable(let file):
                HStack(spacing: 10) {
                    Text(Self.unavailableNote(file))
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

    /// A local diff knows whether a file without hunks is binary or too large to show; GitHub's file list doesn't say.
    nonisolated static func unavailableNote(_ file: PullRequestFile) -> String {
        switch file.isBinary {
        case true?: "Binary file."
        case false?: "Diff too large to show."
        case nil: "Binary file, or a diff too large to show."
        }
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

struct FileHeaderRow: View {
    let file: PullRequestFile
    let isCollapsed: Bool
    /// Why the file is where it is in review order, such as "lockfile" or "touched by 3 open PRs" (M9).
    var reason: String?
    /// What Explain says the file's changes do, once it has read the file (M9 step 6).
    var sentence: String?
    /// Nil when GitHub didn't report it (files past the first 100); the checkbox is hidden then.
    let isViewed: Bool?
    let setViewed: (Bool) -> Void
    let toggle: () -> Void

    var body: some View {
        // The Viewed checkbox sits beside the button that folds the file, not inside it, so it's a control of its own.
        HStack(spacing: 10) {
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
                        if let reason {
                            Text(reason)
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        if let sentence {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(Theme.accent)
                                    .accessibilityHidden(true)
                                Text(SummaryText.markdown(sentence))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .accessibilityLabel("Summary: \(sentence)")
                        }
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        Text("+\(file.additions)").foregroundStyle(Theme.success)
                        Text("−\(file.deletions)").foregroundStyle(Theme.danger)
                    }
                    .font(.caption.monospacedDigit())
                }
                .padding(.leading, 12)
                .padding(.vertical, 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
            if let isViewed {
                Button { setViewed(!isViewed) } label: {
                    Label("Viewed", systemImage: isViewed ? "checkmark.square.fill" : "square")
                        .foregroundStyle(isViewed ? Theme.success : Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .help(isViewed ? "Mark as not viewed" : "Mark as viewed")
                .accessibilityRepresentation {
                    Toggle("Viewed", isOn: Binding(get: { isViewed }, set: { setViewed($0) }))
                }
            }
        }
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
        .padding(.top, 12)
    }

    /// REST file statuses mapped onto GraphQL's `PatchStatus`, which `ChangeTypeBadge` speaks.
    static func changeType(_ status: String) -> String {
        switch status {
        case "added": "ADDED"
        case "removed": "DELETED"
        case "renamed": "RENAMED"
        case "copied": "COPIED"
        case "conflicted": "CONFLICTED"
        default: "MODIFIED"
        }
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

/// A line of code in its syntax colors, for SwiftUI text (blame).
enum DiffText {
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
