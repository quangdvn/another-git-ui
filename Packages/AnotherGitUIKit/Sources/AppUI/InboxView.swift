import AppState
import GHAuth
import GitHubAPI
import SwiftUI

/// One inbox section. Return or double-click opens the pull request on GitHub (the native view comes in M2).
struct InboxView: View {
    let store: InboxStore
    let section: InboxSection
    @State private var selection: Set<PullRequestSummary.ID> = []
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InboxHeader(section: section, content: store.inbox?[section], fetchedAt: store.inbox?.fetchedAt, isRefreshing: store.isRefreshing)
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 12)
            if let banner = store.banner {
                BannerView(banner: banner)
                    .padding(.horizontal, 28)
                    .padding(.bottom, 12)
            }
            list
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.canvas)
        .navigationTitle(section.title)
    }

    @ViewBuilder private var list: some View {
        let pullRequests = store.inbox?[section].pullRequests ?? []
        if !pullRequests.isEmpty {
            List(pullRequests, selection: $selection) { pullRequest in
                PullRequestRow(pullRequest: pullRequest)
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: PullRequestSummary.ID.self) { ids in
                Button("Open on GitHub") { open(ids, in: pullRequests) }
            } primaryAction: { ids in
                open(ids, in: pullRequests)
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
    let section: InboxSection
    let content: Inbox.Section?
    let fetchedAt: Date?
    let isRefreshing: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(section.title)
                .font(Theme.display(26))
                .foregroundStyle(Theme.text)
            if let content {
                Text("\(content.totalCount)")
                    .font(Theme.heading())
                    .foregroundStyle(Theme.textTertiary)
                if content.totalCount > content.pullRequests.count {
                    Text("showing the latest \(content.pullRequests.count)")
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer()
            if isRefreshing {
                ProgressView().controlSize(.small)
            } else if let fetchedAt {
                Text("Updated \(fetchedAt.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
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
