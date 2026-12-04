import AppState
import GitHubAPI
import SwiftUI

/// One inbox row: what, where and who, with review and CI state at a glance.
struct PullRequestRow: View {
    let pullRequest: PullRequestSummary
    /// Why it's in Up Next, under the subtitle (M9).
    var note: String? = nil
    var noteColor: Color = Theme.textSecondary
    var isPinned = false
    /// A selected row's accent fill would hide the note's and the pin's colors, so they take the title's.
    var isSelected = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar(url: pullRequest.authorAvatarURL, login: pullRequest.author ?? "ghost")
            VStack(alignment: .leading, spacing: 4) {
                Text(pullRequest.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                if note != nil || isPinned {
                    HStack(spacing: 4) {
                        if isPinned {
                            Image(systemName: "pin.fill")
                                .foregroundStyle(isSelected ? Theme.text : Theme.accent)
                                .accessibilityLabel("Pinned")
                        }
                        if let note {
                            Text(note)
                                .foregroundStyle(isSelected ? Theme.text : noteColor)
                                .lineLimit(2)
                        }
                    }
                    .font(.caption.weight(.medium))
                }
                HStack(spacing: 6) {
                    if let agent = pullRequest.agent {
                        AgentPill(agent: agent)
                    }
                    if pullRequest.isDraft {
                        Pill("Draft", color: Theme.textTertiary)
                    }
                    if let decision = pullRequest.reviewDecision {
                        ReviewDecisionPill(decision: decision)
                    }
                    HStack(spacing: 3) {
                        Text("+\(pullRequest.additions)").foregroundStyle(Theme.success)
                        Text("−\(pullRequest.deletions)").foregroundStyle(Theme.danger)
                    }
                    .font(.caption.monospacedDigit())
                }
            }
            Spacer(minLength: 6)
            CheckDot(state: pullRequest.checkState)
                .padding(.top, 5)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        let author = pullRequest.author.map { "@\($0)" } ?? "ghost"
        return "\(pullRequest.repository) #\(pullRequest.number) · \(author) · \(pullRequest.updatedAt.formatted(.relative(presentation: .named)))"
    }
}

struct Avatar: View {
    let url: URL?
    let login: String
    var size: CGFloat = 28

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Monogram(text: login, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}

struct CheckDot: View {
    let state: PullRequestSummary.CheckState?

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .help(label)
            .accessibilityLabel(label)
    }

    private var color: Color {
        switch state {
        case .success: Theme.success
        case .failure, .error: Theme.danger
        case .pending, .expected: Theme.warning
        case nil: Theme.border
        }
    }

    private var label: String {
        switch state {
        case .success: "Checks passed"
        case .failure, .error: "Checks failed"
        case .pending, .expected: "Checks running"
        case nil: "No checks"
        }
    }
}

/// Who opened a pull request when it wasn't a person (M9): a coding agent by name, or "Bot" for another app.
struct AgentPill: View {
    let agent: PullRequestAgent

    var body: some View {
        Pill(agent.name, systemImage: agent.isAgent ? Self.agentImage : "gearshape", color: agent.isAgent ? Theme.info : Theme.textTertiary)
            .help(agent.isAgent ? "Opened by \(agent.name), a coding agent" : "Opened by an app")
            .accessibilityLabel(agent.isAgent ? "By \(agent.name), a coding agent" : "By an app")
    }

    static let agentImage = "wand.and.stars"
}

/// Shows only the pull requests coding agents opened, and says how many of those have waited more than a day (M9).
struct AgentsFilterChip: View {
    let summary: AgentsSummary
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Label(title, systemImage: AgentPill.agentImage)
        }
        .toggleStyle(.button)
        .controlSize(.small)
        .help(isOn ? "Show every pull request" : "Show only the pull requests coding agents opened")
    }

    private var title: String {
        let agents = "Agents \(summary.count)"
        return summary.waitingOverADay > 0 ? "\(agents) · \(summary.waitingOverADay) waiting over a day" : agents
    }
}

struct ReviewDecisionPill: View {
    let decision: PullRequestSummary.ReviewDecision

    var body: some View {
        switch decision {
        case .approved: Pill("Approved", systemImage: "checkmark", color: Theme.success)
        case .changesRequested: Pill("Changes requested", systemImage: "arrow.uturn.backward", color: Theme.danger)
        case .reviewRequired: Pill("Review required", systemImage: "eye", color: Theme.info)
        }
    }
}
