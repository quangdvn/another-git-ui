import GitHubAPI
import SwiftUI

/// One inbox row: what, where and who, with review and CI state at a glance.
struct PullRequestRow: View {
    let pullRequest: PullRequestSummary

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
                HStack(spacing: 6) {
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
