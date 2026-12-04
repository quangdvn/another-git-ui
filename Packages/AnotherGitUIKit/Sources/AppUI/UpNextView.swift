import AppState
import GitHubAPI
import SwiftUI

/// Up Next beside the selected pull request's detail (M9).
struct UpNextSplitView: View {
    let model: AppModel
    let store: InboxStore

    var body: some View {
        @Bindable var navigation = model.navigation
        FocusSplit(screen: .inbox, idealListWidth: 380, maxListWidth: 560) {
            UpNextView(store: store, selection: $navigation.upNextPullRequest)
        } detail: {
            if let id = navigation.upNextPullRequest, let summary = store.pullRequest(id), let pullRequest = model.pullRequest(summary) {
                PullRequestDetailView(store: pullRequest, model: model)
                    .id(summary.id)
            } else {
                NoPullRequestSelected()
            }
        }
    }
}

/// The inbox ranked by what's blocking someone: a group for each kind of wait, a reason on each row, and pins and
/// snoozes in each row's menu. Return or a double-click opens the pull request on GitHub, as in the sections.
struct UpNextView: View {
    static let title = "Up Next"
    static let systemImage = "list.star"

    let store: InboxStore
    @Binding var selection: PullRequestSummary.ID?
    @State private var showsSnoozed = false
    @Environment(\.openURL) private var openURL
    @Environment(\.paneControls) private var paneControls

    var body: some View {
        let upNext = store.upNext
        let agents = AgentsSummary(store.pullRequests(in: .upNext))
        let agentsOnly = store.agentsOnly.contains(.upNext)
        VStack(alignment: .leading, spacing: 0) {
            InboxHeader(title: Self.title, count: store.inbox == nil ? nil : upNext.waitingOnViewer, fetchedAt: store.inbox?.fetchedAt, isRefreshing: store.isRefreshing)
                .help("The number waiting on you: ready to merge, blocked, asking for your review, or replied to")
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 10)
            if agents.count > 0 {
                AgentsFilterChip(summary: agents, isOn: Binding(get: { agentsOnly }, set: { selection = store.setAgentsOnly(.upNext, $0, keeping: selection) }))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }
            if let banner = store.banner {
                BannerView(banner: banner)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }
            list(agentsOnly ? upNext.keeping { $0.pullRequest.agent?.isAgent == true } : upNext, agentsOnly: agentsOnly)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.canvas)
        .navigationTitle(Self.title)
        .onChange(of: selection, initial: true) { _, id in
            store.reveal(id, in: .upNext)
        }
    }

    @ViewBuilder private func list(_ upNext: UpNext, agentsOnly: Bool) -> some View {
        if store.inbox == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if upNext.sections.isEmpty, upNext.snoozed.isEmpty {
            EmptyUpNext()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let items = upNext.sections.flatMap(\.items) + upNext.snoozed
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    ForEach(upNext.sections) { section in
                        Section {
                            ForEach(section.items) { item in
                                row(item, isSnoozed: false)
                            }
                        } header: {
                            UpNextGroupHeader(title: section.group.title, count: section.items.count)
                        }
                    }
                    if !upNext.snoozed.isEmpty {
                        Section {
                            if showsSnoozed {
                                ForEach(upNext.snoozed) { item in
                                    row(item, isSnoozed: true)
                                }
                            }
                        } header: {
                            HStack {
                                UpNextGroupHeader(title: "Snoozed", count: upNext.snoozed.count)
                                Spacer()
                                Button(showsSnoozed ? "Hide" : "Show") { showsSnoozed.toggle() }
                                    .buttonStyle(.borderless)
                                    .font(.caption)
                                    .help(showsSnoozed ? "Hide the snoozed pull requests" : "Show the snoozed pull requests")
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: PullRequestSummary.ID.self) { ids in
                    menu(ids, in: items)
                } primaryAction: { ids in
                    if let paneControls, paneControls.focus == .list {
                        paneControls.set(.both)
                    } else {
                        open(ids, in: items)
                    }
                }
                .onChange(of: selection, initial: true) { _, id in
                    if let id {
                        proxy.scrollTo(id)
                    }
                }
                // Hidden by the Agents filter, which goes off for it.
                .onChange(of: agentsOnly) { _, isOn in
                    if !isOn, let selection {
                        proxy.scrollTo(selection)
                    }
                }
            }
        }
    }

    private func row(_ item: UpNext.Item, isSnoozed: Bool) -> some View {
        PullRequestRow(
            pullRequest: item.pullRequest,
            note: Self.note(item),
            noteColor: isSnoozed ? Theme.textTertiary : Self.color(item.group),
            isPinned: item.isPinned,
            isSelected: selection == item.id
        )
        .accessibilityActions {
            menu([item.id], in: [item])
        }
    }

    /// Pin, snooze and open, for one or several selected rows; also each row's VoiceOver actions.
    @ViewBuilder private func menu(_ ids: Set<PullRequestSummary.ID>, in items: [UpNext.Item]) -> some View {
        let chosen = items.filter { ids.contains($0.id) }
        if !chosen.isEmpty {
            if chosen.allSatisfy(\.isPinned) {
                Button("Unpin") { store.pin(ids, false) }
            } else {
                Button("Pin to Top") { store.pin(ids, true) }
            }
            Divider()
            Button("Snooze for a Day") { store.snooze(ids, .day) }
            Button("Snooze for a Week") { store.snooze(ids, .week) }
            Button("Snooze Until the Next Push") { store.snooze(ids, .nextPush) }
                .disabled(chosen.contains { $0.pullRequest.headRefOid == nil })
            if chosen.contains(where: { store.marks[$0.id].isSnoozed($0.pullRequest, at: .now) }) {
                Button("Unsnooze") { store.unsnooze(ids) }
            }
            Divider()
            Button("Open on GitHub") { open(ids, in: items) }
        }
    }

    private func open(_ ids: Set<PullRequestSummary.ID>, in items: [UpNext.Item]) {
        for item in items where ids.contains(item.id) {
            openURL(item.pullRequest.url)
        }
    }

    /// The row's reasons, such as "Checks failing · Conflicts with main".
    static func note(_ item: UpNext.Item) -> String? {
        item.reasons.isEmpty ? nil : item.reasons.map { $0.text() }.joined(separator: " · ")
    }

    static func color(_ group: UpNext.Group) -> Color {
        switch group {
        case .readyToMerge: Theme.success
        case .blocked: Theme.danger
        case .needsReview: Theme.info
        case .replies: Theme.accent
        case .pinned, .waiting: Theme.textSecondary
        case .drafts: Theme.textTertiary
        }
    }
}

struct UpNextGroupHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Text("\(count)")
                .foregroundStyle(Theme.textTertiary)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Theme.textSecondary)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct EmptyUpNext: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text("Nothing waiting on you")
                .font(Theme.heading(20))
                .foregroundStyle(Theme.text)
            Text("Your pull requests and the reviews you're asked for show up here, most urgent first.")
                .foregroundStyle(Theme.textSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
    }
}
