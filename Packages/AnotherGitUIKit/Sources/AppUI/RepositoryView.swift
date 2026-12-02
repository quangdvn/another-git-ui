import AppState
import GitEngine
import SwiftUI

/// A linked repository: what it is, its history as a graph a page at a time, and the selected commit beside it.
struct RepositoryView: View {
    let store: RepositoryStore
    /// Which account the repository's GitHub lookups use (CR-03).
    var account: RepositoryAccountChip?
    @State private var selection: HistoryRow.ID?
    /// A history or a blame, opened from a diff's context menu, in place of the graph.
    @State private var destination: RepositoryDestination?
    @FocusState private var isHistoryFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RepositoryHeader(repository: store.repository, info: store.info, isLoading: store.isLoading, account: account) {
                destination = .compare
            }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 12)
            RepositoryNotices(store: store)
            Rectangle().fill(Theme.border).frame(height: 1)
            switch destination {
            case .history(let scope):
                ScopedHistoryView(store: store.historyStore(for: scope), repository: store, onOpen: { destination = $0 }) {
                    destination = nil
                }
                .id(destination)
            case .blame(let path, let revision):
                BlameView(store: store.blameStore(path: path, revision: revision)) {
                    destination = nil
                }
                .id(destination)
            case .compare:
                CompareView(store: store.compareStore(), repository: store, onOpen: { destination = $0 }) {
                    destination = nil
                }
            case nil:
                HSplitView {
                    history
                        .frame(minWidth: SplitWidths.list, idealWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                    // A stable container: only its content changes with the selection, so the divider stays put.
                    ZStack {
                        if let row = store.rows.first(where: { $0.id == selection }) {
                            CommitDetailView(store: store.commitStore(for: row.commit), gitHub: store.info?.gitHub) { destination = $0 }
                                .id(row.id)
                        }
                    }
                    .frame(minWidth: SplitWidths.detail, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.canvas)
        .navigationTitle(store.repository.name)
        .task {
            if store.info == nil {
                await store.load()
            }
        }
        // Like a mail list: the newest commit is selected, so the detail pane starts with something in it.
        .onChange(of: store.rows.first?.id, initial: true) { _, first in
            if selection == nil || !store.rows.contains(where: { $0.id == selection }) {
                selection = first
            }
        }
    }

    @ViewBuilder private var history: some View {
        if let error = store.error, store.rows.isEmpty {
            ProblemNote(message: error, command: nil)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if store.info == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.rows.isEmpty {
            Text("No commits yet")
                .font(Theme.heading(18))
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // Rows of one fixed height, with no gaps between them, so the graph's lines join up from row to row.
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(store.rows) { row in
                            HistoryRowView(row: row, columns: store.graphColumns, isSelected: row.id == selection)
                                .id(row.id)
                                .contentShape(.rect)
                                .onTapGesture {
                                    selection = row.id
                                    isHistoryFocused = true
                                }
                                .onAppear {
                                    if row.id == store.rows.last?.id {
                                        Task { await store.loadMore() }
                                    }
                                }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .focusable()
                .focused($isHistoryFocused)
                .focusEffectDisabled()
                .onKeyPress(.downArrow) { move(1, proxy) }
                .onKeyPress(.upArrow) { move(-1, proxy) }
            }
        }
    }

    /// ↑ and ↓ move the selection, scrolling it into view and loading the next page near the end.
    private func move(_ offset: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !store.rows.isEmpty else { return .ignored }
        let index = store.rows.firstIndex { $0.id == selection } ?? -offset
        let next = min(max(index + offset, 0), store.rows.count - 1)
        selection = store.rows[next].id
        proxy.scrollTo(store.rows[next].id)
        if next >= store.rows.count - 20 {
            Task { await store.loadMore() }
        }
        return .handled
    }
}

struct HistoryRowView: View {
    let row: HistoryRow
    let columns: Int
    var isSelected = false

    var body: some View {
        HStack(spacing: 10) {
            GraphCell(row: row.graph, columns: columns, isMerge: row.commit.parents.count > 1, isHead: row.commit.refs.contains(where: \.isHead))
            CommitRow(commit: row.commit)
        }
        .padding(.horizontal, 16)
        .frame(height: GraphCell.rowHeight, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Theme.accent.opacity(0.12) : .clear)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// One row of the commit graph: lines from the children above, the commit's dot, and lines down to its parents.
/// Lines take their lane's color; the overflow column, shared by every lane past the limit, is dashed and muted.
struct GraphCell: View {
    // Read by the Canvas renderer, which doesn't run on the main actor.
    nonisolated static let rowHeight: CGFloat = 44
    nonisolated static let laneWidth: CGFloat = 14
    nonisolated static let palette = [Theme.accent, Theme.info, Theme.success, Theme.warning, Theme.danger, Theme.syntaxFunction]

    let row: GraphRow
    let columns: Int
    var isMerge = false
    var isHead = false

    var body: some View {
        Canvas { context, size in
            let middle = size.height / 2
            let radius: CGFloat = 4
            let ringRadius = radius + 3
            func x(_ column: Int) -> CGFloat {
                Self.laneWidth * (CGFloat(column) + 0.5)
            }
            var lanes = context
            if isHead {
                // The lanes stop 2 pt short of the HEAD ring, so it doesn't look threaded on them (CR-08). A clip, not
                // a painted halo, so the gap looks the same on a selected row's tint.
                let gap = ringRadius + 0.7 + 2
                var outside = Path(CGRect(origin: .zero, size: size))
                outside.addEllipse(in: CGRect(x: x(row.lane) - gap, y: middle - gap, width: gap * 2, height: gap * 2))
                lanes.clip(to: outside, style: FillStyle(eoFill: true))
            }
            func stroke(_ column: Int, _ build: (inout Path) -> Void) {
                var path = Path()
                build(&path)
                let dash: [CGFloat] = column >= GraphLayout.defaultMaxLanes ? [2, 3] : []
                lanes.stroke(path, with: .color(Self.color(column)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: dash))
            }
            for column in row.passing {
                stroke(column) { path in
                    path.move(to: CGPoint(x: x(column), y: 0))
                    path.addLine(to: CGPoint(x: x(column), y: size.height))
                }
            }
            for column in row.incoming {
                stroke(column) { path in
                    path.move(to: CGPoint(x: x(column), y: 0))
                    path.addCurve(to: CGPoint(x: x(row.lane), y: middle), control1: CGPoint(x: x(column), y: middle * 0.6), control2: CGPoint(x: x(row.lane), y: middle * 0.4))
                }
            }
            for column in row.outgoing {
                stroke(column) { path in
                    path.move(to: CGPoint(x: x(row.lane), y: middle))
                    path.addCurve(to: CGPoint(x: x(column), y: size.height), control1: CGPoint(x: x(row.lane), y: middle * 1.6), control2: CGPoint(x: x(column), y: middle * 1.4))
                }
            }
            let dot = Path(ellipseIn: CGRect(x: x(row.lane) - radius, y: middle - radius, width: radius * 2, height: radius * 2))
            if isMerge {
                context.fill(dot, with: .color(Theme.canvas))
                context.stroke(dot, with: .color(Self.color(row.lane)), lineWidth: 1.6)
            } else {
                context.fill(dot, with: .color(Self.color(row.lane)))
            }
            if isHead {
                let ring = Path(ellipseIn: CGRect(x: x(row.lane) - ringRadius, y: middle - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
                context.stroke(ring, with: .color(Theme.accentStrong), lineWidth: 1.4)
            }
        }
        .frame(width: Self.laneWidth * CGFloat(max(columns, 1)))
        .accessibilityHidden(true)
    }

    nonisolated static func color(_ column: Int) -> Color {
        column >= GraphLayout.defaultMaxLanes ? Theme.textTertiary : palette[column % palette.count]
    }
}

struct RepositoryHeader: View {
    let repository: Repository
    let info: RepositoryInfo?
    let isLoading: Bool
    var account: RepositoryAccountChip?
    /// Nil hides "Compare…".
    var onCompare: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(repository.name)
                    .font(Theme.display(24))
                    .foregroundStyle(Theme.text)
                Spacer()
                if isLoading {
                    ProgressView().controlSize(.small)
                }
                if let onCompare, info != nil {
                    Button("Compare…", systemImage: "arrow.left.arrow.right", action: onCompare)
                        .buttonStyle(.glass)
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                        .help("Compare two branches, remote branches or tags (⇧⌘C)")
                }
            }
            Text(repository.path)
                .font(.caption.monospaced())
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            if let info {
                HStack(spacing: 6) {
                    HeadPill(head: info.head)
                    if let gitHub = info.gitHub {
                        Pill(gitHub.host == "github.com" ? gitHub.fullName : "\(gitHub.host)/\(gitHub.fullName)", systemImage: "link", color: Theme.info)
                    }
                    if let account {
                        account
                    }
                    if info.repository.isBare {
                        Pill("Bare", color: Theme.textTertiary)
                    }
                    if info.objectFormat != "sha1" {
                        Pill(info.objectFormat.uppercased(), color: Theme.textTertiary)
                    }
                }
            }
        }
    }
}

struct HeadPill: View {
    let head: RepositoryInfo.Head

    var body: some View {
        switch head {
        case .branch(let name): Pill(name, systemImage: "arrow.triangle.branch", color: Theme.accentStrong)
        case .unborn(let name): Pill("\(name), no commits yet", systemImage: "arrow.triangle.branch", color: Theme.textTertiary)
        case .detached(let id): Pill("Detached at \(id.prefix(7))", systemImage: "scope", color: Theme.warning)
        }
    }
}

/// One commit: its refs and subject, then the short ID, author and age.
struct CommitRow: View {
    let commit: Commit

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                ForEach(commit.refs, id: \.self) { RefPill(ref: $0) }
                Text(commit.subject)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                Text(commit.shortID).font(.caption.monospaced())
                Text("·")
                Text(commit.authorName)
                Text("·")
                Text(commit.authorDate.formatted(.relative(presentation: .named)))
            }
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)
            .lineLimit(1)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

struct RefPill: View {
    let ref: Ref

    var body: some View {
        // Long names truncate in the middle; the help tag has the whole name.
        CappedWidth(maxWidth: 220) { pill }
            .help(ref.name)
    }

    @ViewBuilder private var pill: some View {
        switch ref.kind {
        case .head: Pill("HEAD", systemImage: "scope", color: Theme.warning)
        case .branch: Pill(ref.name, systemImage: ref.isHead ? "checkmark" : "arrow.triangle.branch", color: Theme.accentStrong)
        case .remoteBranch: Pill(ref.name, systemImage: "cloud", color: Theme.info)
        case .tag: Pill(ref.name, systemImage: "tag", color: Theme.success)
        }
    }
}
