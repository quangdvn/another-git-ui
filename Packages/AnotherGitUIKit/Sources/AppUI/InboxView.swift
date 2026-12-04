import AppState
import GHAuth
import GitHubAPI
import SwiftUI

/// The inbox list beside the selected pull request's detail. Each section keeps its own selection.
struct InboxSplitView: View {
    let model: AppModel
    let store: InboxStore
    let section: InboxSection

    var body: some View {
        @Bindable var navigation = model.navigation
        FocusSplit(screen: .inbox, idealListWidth: 380, maxListWidth: 560) {
            InboxView(store: store, section: section, selection: $navigation.pullRequests[section])
        } detail: {
            if let summary = store.inbox?[section].pullRequests.first(where: { $0.id == navigation.pullRequests[section] }),
               let pullRequest = model.pullRequest(summary) {
                PullRequestDetailView(store: pullRequest, model: model)
                    .id(summary.id)
            } else {
                NoPullRequestSelected()
            }
        }
    }
}

/// The detail side of an inbox list with nothing selected.
struct NoPullRequestSelected: View {
    var body: some View {
        Text("Select a pull request")
            .font(Theme.heading(18))
            .foregroundStyle(Theme.textTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
            .overlay(alignment: .topTrailing) {
                PaneButtons().padding(12)
            }
    }
}

/// The smallest list and detail widths of the content splits, and the sidebar's range. The window's minimum width
/// fits the widest sidebar plus the content's minimum, so content is never laid out wider than the window (BF-05):
/// the split view keeps a sidebar the user widened rather than shrinking it.
enum SplitWidths {
    static let list: CGFloat = 260
    static let detail: CGFloat = 340
    /// Both sides and the divider.
    static let content = list + detail + 1
    static let sidebar: CGFloat = 200
    static let sidebarMax: CGFloat = 300
    static let window = sidebarMax + 1 + content
}

/// One inbox section. Selecting a row shows its detail; Return or double-click opens it on GitHub, or brings back the
/// detail if it was put away (CR-10).
struct InboxView: View {
    let store: InboxStore
    let section: InboxSection
    @Binding var selection: PullRequestSummary.ID?
    @Environment(\.openURL) private var openURL
    @Environment(\.paneControls) private var paneControls

    var body: some View {
        let list = InboxList.section(section)
        let agents = AgentsSummary(store.pullRequests(in: list))
        let agentsOnly = store.agentsOnly.contains(list)
        VStack(alignment: .leading, spacing: 0) {
            InboxHeader(section: section, content: store.inbox?[section], fetchedAt: store.inbox?.fetchedAt, isRefreshing: store.isRefreshing)
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 10)
            if agents.count > 0 {
                AgentsFilterChip(summary: agents, isOn: Binding(get: { agentsOnly }, set: { selection = store.setAgentsOnly(list, $0, keeping: selection) }))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }
            if let banner = store.banner {
                BannerView(banner: banner)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
            }
            self.list(agentsOnly: agentsOnly)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.canvas)
        .navigationTitle(section.title)
        .onChange(of: selection, initial: true) { _, id in
            store.reveal(id, in: list)
        }
    }

    @ViewBuilder private func list(agentsOnly: Bool) -> some View {
        let all = store.inbox?[section].pullRequests ?? []
        let pullRequests = agentsOnly ? all.filter { $0.agent?.isAgent == true } : all
        if !pullRequests.isEmpty {
            ScrollViewReader { proxy in
                List(pullRequests, selection: $selection) { pullRequest in
                    PullRequestRow(pullRequest: pullRequest)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: PullRequestSummary.ID.self) { ids in
                    Button("Open on GitHub") { open(ids, in: pullRequests) }
                } primaryAction: { ids in
                    if let paneControls, paneControls.focus == .list {
                        paneControls.set(.both)
                    } else {
                        open(ids, in: pullRequests)
                    }
                }
                // A pull request chosen in the command palette may be further down.
                .onChange(of: selection, initial: true) { _, id in
                    if let id {
                        proxy.scrollTo(id)
                    }
                }
                // Or hidden by the Agents filter, which goes off for it.
                .onChange(of: agentsOnly) { _, isOn in
                    if !isOn, let selection {
                        proxy.scrollTo(selection)
                    }
                }
            }
        } else if store.inbox == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EmptyInbox(section: section)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func open(_ ids: Set<PullRequestSummary.ID>, in pullRequests: [PullRequestSummary]) {
        for pullRequest in pullRequests where ids.contains(pullRequest.id) {
            openURL(pullRequest.url)
        }
    }
}

struct InboxHeader: View {
    let title: String
    let count: Int?
    /// How many are listed, said when fewer than `count`.
    var listed: Int?
    let fetchedAt: Date?
    let isRefreshing: Bool

    init(title: String, count: Int?, listed: Int? = nil, fetchedAt: Date?, isRefreshing: Bool) {
        self.title = title
        self.count = count
        self.listed = listed
        self.fetchedAt = fetchedAt
        self.isRefreshing = isRefreshing
    }

    init(section: InboxSection, content: Inbox.Section?, fetchedAt: Date?, isRefreshing: Bool) {
        self.init(title: section.title, count: content?.totalCount, listed: content?.pullRequests.count, fetchedAt: fetchedAt, isRefreshing: isRefreshing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title)
                    .font(Theme.display(24))
                    .foregroundStyle(Theme.text)
                if let count {
                    Text("\(count)")
                        .font(Theme.heading())
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                if isRefreshing {
                    ProgressView().controlSize(.small)
                }
            }
            if let caption {
                caption
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var caption: Text? {
        var parts: [Text] = []
        if let fetchedAt {
            // Formatted against the current date as it passes, so it keeps up while the screen is shown (BF-14).
            parts.append(Text("Updated \(.currentDate, format: Self.updated(fetchedAt))"))
        }
        if let count, let listed, count > listed {
            parts.append(Text("showing the latest \(listed)"))
        }
        guard let first = parts.first else { return nil }
        return parts.dropFirst().reduce(first) { Text("\($0) · \($1)") }
    }

    /// "2 minutes ago": how long before the date it formats the inbox was fetched.
    nonisolated static func updated(_ fetchedAt: Date) -> Date.AnchoredRelativeFormatStyle {
        Date.AnchoredRelativeFormatStyle(anchor: fetchedAt, presentation: .named)
    }
}

struct BannerView: View {
    let banner: InboxStore.Banner
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                switch banner {
                case .signInAgain(let account):
                    CommandChip("gh auth login -h \(account.host)")
                case .ssoRequired(let url):
                    Button("Authorize on GitHub…") { openURL(url) }
                        .buttonStyle(.glass)
                default:
                    EmptyView()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(color.opacity(0.10), in: .rect(cornerRadius: Theme.controlRadius + 2, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.controlRadius + 2, style: .continuous)
                .strokeBorder(color.opacity(0.35), lineWidth: 1)
        }
    }

    private var message: String {
        switch banner {
        case .signInAgain(let account):
            "GitHub rejected the token for \(account). Sign in again in a terminal, then refresh."
        case .ssoRequired:
            "An organization requires single sign-on for this token. Authorize it, then refresh."
        case .partialResults(let organizations):
            "Results from \(organizations == 1 ? "1 organization are" : "\(organizations) organizations are") hidden until single sign-on is authorized for gh's token."
        case .rateLimited(let until):
            "GitHub's rate limit is used up. Try again after \(until.formatted(date: .omitted, time: .shortened))."
        case .failed(let message):
            message
        }
    }

    private var icon: String {
        switch banner {
        case .signInAgain: "person.crop.circle.badge.exclamationmark"
        case .ssoRequired: "lock.shield"
        case .partialResults: "eye.slash"
        case .rateLimited: "hourglass"
        case .failed: "exclamationmark.triangle"
        }
    }

    private var color: Color {
        switch banner {
        case .signInAgain, .failed: Theme.danger
        case .ssoRequired, .partialResults, .rateLimited: Theme.warning
        }
    }
}

struct EmptyInbox: View {
    let section: InboxSection

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text(title)
                .font(Theme.heading(20))
                .foregroundStyle(Theme.text)
            Text(detail)
                .foregroundStyle(Theme.textSecondary)
        }
        .multilineTextAlignment(.center)
    }

    private var title: String {
        switch section {
        case .reviewRequested: "You're all caught up"
        case .authored: "No open pull requests"
        case .assigned: "Nothing assigned"
        case .mentioned: "No mentions"
        }
    }

    private var detail: String {
        switch section {
        case .reviewRequested: "No pull requests are waiting for your review."
        case .authored: "Pull requests you open appear here."
        case .assigned: "Pull requests assigned to you appear here."
        case .mentioned: "Open pull requests that mention you appear here."
        }
    }
}

struct NoAccountView: View {
    let openSetup: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("No GitHub account yet")
                .font(Theme.heading(22))
                .foregroundStyle(Theme.text)
            Text("Sign in with gh, then check again in Setup.")
                .foregroundStyle(Theme.textSecondary)
            Button("Open Setup", action: openSetup)
                .buttonStyle(.glassProminent)
                .tint(Theme.accentStrong)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
    }
}

extension InboxSection {
    var systemImage: String {
        switch self {
        case .reviewRequested: "eye"
        case .authored: "arrow.triangle.pull"
        case .assigned: "person.crop.circle.badge.checkmark"
        case .mentioned: "at"
        }
    }
}
