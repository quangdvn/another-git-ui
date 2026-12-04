import AppState
import GitHubAPI
import SwiftUI

/// The native pull request page (M2): an Overview tab (header, reviewers, description, files, threads,
/// checks) and a Files tab with the full diff.
struct PullRequestDetailView: View {
    enum Tab {
        case overview
        case files
    }

    let store: PullRequestStore
    /// For "Check Out…", which needs the linked repositories.
    var model: AppModel?
    @State private var tab: Tab = .overview

    var body: some View {
        VStack(spacing: 0) {
            // In a split, the pane's buttons sit at the end of this bar (CR-10); a hidden copy at the start keeps the
            // tabs centred.
            HStack(spacing: 8) {
                PaneButtons().hidden()
                Spacer(minLength: 0)
                Picker("View", selection: $tab) {
                    Text("Overview").tag(Tab.overview)
                    Text(store.detail.map { "Files \($0.changedFiles)" } ?? "Files").tag(Tab.files)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 240)
                .layoutPriority(1)
                Spacer(minLength: 0)
                PaneButtons()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Rectangle().fill(Theme.border).frame(height: 1)
            switch tab {
            case .overview:
                ScrollView {
                    PullRequestDetailContent(
                        summary: store.summary,
                        detail: store.detail,
                        errorMessage: store.errorMessage,
                        isLoading: store.isLoading,
                        showsDescription: true,
                        store: store,
                        model: model
                    )
                    .padding(28)
                    .frame(maxWidth: 880, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            case .files:
                PullRequestFilesView(store: store)
            }
        }
        .background(Theme.canvas)
        .task { await store.load() }
    }
}

struct PullRequestDetailContent: View {
    let summary: PullRequestSummary
    let detail: PullRequestDetail?
    let errorMessage: String?
    let isLoading: Bool
    /// Off in snapshots: WebViews don't render through ImageRenderer.
    var showsDescription = true
    /// Nil in snapshots, which hides Merge and Log.
    var store: PullRequestStore?
    /// Nil hides "Check Out…".
    var model: AppModel?
    @State private var logCheck: PullRequestDetail.Check?
    /// An Actions run opened from its check (CR-20).
    @State private var runStore: WorkflowRunStore?
    @State private var showsMerge = false
    @State private var checksOut = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if let store, store.explanation.state != .idle {
                SummaryCard(store: store.explanation)
            }
            if let errorMessage {
                ProblemNote(message: errorMessage, command: nil)
                    .padding(12)
                    .background(Theme.danger.opacity(0.10), in: .rect(cornerRadius: Theme.controlRadius + 2, style: .continuous))
            }
            if let detail {
                reviewers(detail)
                if showsDescription {
                    Card {
                        if detail.bodyHTML.isEmpty {
                            Text("No description provided.").foregroundStyle(Theme.textTertiary)
                        } else {
                            HTMLView(html: detail.bodyHTML, baseURL: summary.url)
                        }
                    }
                }
                files(detail)
                if !detail.threads.isEmpty {
                    threads(detail)
                }
                if !detail.checks.isEmpty {
                    checks(detail)
                }
            } else if isLoading {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
            }
        }
        .sheet(item: $runStore) { run in
            WorkflowRunView(store: run) { runStore = nil }
        }
        .sheet(item: $logCheck) { check in
            if let store {
                JobLogView(store: store, check: check) { logCheck = nil }
            }
        }
        .sheet(isPresented: $showsMerge) {
            if let store {
                MergeSheet(store: store) { showsMerge = false }
            }
        }
        .sheet(isPresented: $checksOut) {
            if let model {
                CheckOutSheet(model: model, pullRequest: summary) { checksOut = false }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatePill(state: detail?.state ?? .open, isDraft: detail?.isDraft ?? summary.isDraft)
                Text(verbatim: "\(summary.repository) #\(summary.number)")
                    .font(.callout)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                AdaptiveButtons {
                    if let store {
                        Button("Explain", systemImage: "sparkles", action: store.explanation.start)
                            .disabled(store.explanation.isWorking)
                            .help("Summarize this pull request with Apple Intelligence, on this Mac")
                    }
                    Button("Open on GitHub", systemImage: "arrow.up.right.square") { openURL(summary.url) }
                        .help("Open this pull request on GitHub")
                    if model != nil, detail?.state == .open {
                        Button("Check Out…", systemImage: "arrow.down.to.line") { checksOut = true }
                            .help("Check the pull request out in a worktree of a linked local clone")
                    }
                    if store != nil, let detail, detail.state == .open, !detail.isDraft, detail.viewerCanMerge {
                        Button("Merge…", systemImage: "arrow.triangle.merge") { showsMerge = true }
                            .buttonStyle(.glassProminent)
                            .tint(Theme.accentStrong)
                            .help("Merge this pull request")
                    }
                }
                .buttonStyle(.glass)
            }
            Text(summary.title)
                .font(Theme.display(24))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: 8, lineSpacing: 6) {
                HStack(spacing: 8) {
                    Avatar(url: summary.authorAvatarURL, login: summary.author ?? "ghost", size: 20)
                    Text("\(summary.author.map { "@\($0)" } ?? "ghost") wants to merge")
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    if let agent = summary.agent {
                        AgentPill(agent: agent)
                    }
                }
                if let detail {
                    HStack(spacing: 6) {
                        BranchChip(name: detail.headRef)
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.textTertiary)
                        BranchChip(name: detail.baseRef)
                    }
                }
            }
            .font(.callout)
            FlowLayout(spacing: 8, lineSpacing: 6) {
                HStack(spacing: 4) {
                    Text("+\(detail?.additions ?? summary.additions)").foregroundStyle(Theme.success)
                    Text("−\(detail?.deletions ?? summary.deletions)").foregroundStyle(Theme.danger)
                }
                .font(.callout.monospacedDigit())
                if let detail {
                    Text(detail.changedFiles == 1 ? "1 file" : "\(detail.changedFiles) files")
                        .font(.callout)
                        .foregroundStyle(Theme.textTertiary)
                    switch detail.mergeable {
                    case .mergeable: Pill("No conflicts", systemImage: "checkmark", color: Theme.success)
                    case .conflicting: Pill("Conflicts", systemImage: "exclamationmark.triangle", color: Theme.danger)
                    case .unknown: EmptyView()
                    }
                }
                if let decision = detail?.reviewDecision ?? summary.reviewDecision {
                    ReviewDecisionPill(decision: decision)
                }
            }
        }
    }

    @ViewBuilder private func reviewers(_ detail: PullRequestDetail) -> some View {
        if !detail.requestedReviewers.isEmpty || !detail.latestReviews.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Reviewers").font(Theme.heading(17)).foregroundStyle(Theme.text)
                    ForEach(detail.latestReviews.indices, id: \.self) { index in
                        let review = detail.latestReviews[index]
                        HStack(spacing: 8) {
                            Text(review.author.map { "@\($0)" } ?? "ghost").foregroundStyle(Theme.text)
                            Spacer()
                            ReviewStatePill(state: review.state)
                        }
                    }
                    ForEach(detail.requestedReviewers, id: \.self) { reviewer in
                        HStack(spacing: 8) {
                            Text("@\(reviewer)").foregroundStyle(Theme.text)
                            Spacer()
                            Pill("Awaiting review", systemImage: "clock", color: Theme.textTertiary)
                        }
                    }
                }
            }
        }
    }

    private func files(_ detail: PullRequestDetail) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Files changed").font(Theme.heading(17)).foregroundStyle(Theme.text)
                    Text("\(detail.fileCount)").font(Theme.heading(17)).foregroundStyle(Theme.textTertiary)
                    Spacer()
                    let viewed = detail.files.filter(\.isViewed).count
                    Text("\(viewed) of \(detail.fileCount) viewed").font(.caption).foregroundStyle(Theme.textTertiary)
                }
                ForEach(detail.files) { file in
                    HStack(spacing: 10) {
                        ChangeTypeBadge(changeType: file.changeType)
                        Text(file.path)
                            .font(Theme.code)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .textSelection(.enabled)
                        Spacer(minLength: 8)
                        HStack(spacing: 4) {
                            Text("+\(file.additions)").foregroundStyle(Theme.success)
                            Text("−\(file.deletions)").foregroundStyle(Theme.danger)
                        }
                        .font(.caption.monospacedDigit())
                        Image(systemName: file.isViewed ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(file.isViewed ? Theme.success : Theme.border)
                            .help(file.isViewed ? "Viewed" : "Not viewed yet")
                    }
                }
                if detail.fileCount > detail.files.count {
                    Text("\(detail.fileCount - detail.files.count) more files appear with the diff view.")
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
        }
    }

    private func threads(_ detail: PullRequestDetail) -> some View {
        ReviewThreadsCard(detail: detail, store: store)
    }

    private func checks(_ detail: PullRequestDetail) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Checks").font(Theme.heading(17)).foregroundStyle(Theme.text)
                    Spacer()
                    let failed = detail.checks.filter { $0.outcome == .failure }.count
                    let pending = detail.checks.filter { $0.outcome == .pending }.count
                    Text(failed > 0 ? "\(failed) failing" : pending > 0 ? "\(pending) running" : "All passed")
                        .font(.caption)
                        .foregroundStyle(failed > 0 ? Theme.danger : Theme.textTertiary)
                }
                ForEach(detail.checks) { check in
                    HStack(spacing: 10) {
                        CheckOutcomeIcon(outcome: check.outcome)
                        Text(check.name).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer()
                        if store != nil, check.jobID != nil {
                            Button("Log") { logCheck = check }
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.accentStrong)
                                .font(.caption)
                        }
                        if let run = store?.workflowRun(for: check) {
                            // An Actions job: its run, in the app (CR-20).
                            Button("Details") { runStore = run }
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.accentStrong)
                                .font(.caption)
                                .help("Show this job's workflow run: its jobs, steps and logs")
                        } else if let url = check.url {
                            Button("Details") { openURL(url) }
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.accentStrong)
                                .font(.caption)
                                .help("Open this check on its own site")
                        }
                    }
                }
            }
        }
    }
}

struct StatePill: View {
    let state: PullRequestDetail.State
    let isDraft: Bool

    var body: some View {
        Group {
            switch (state, isDraft) {
            case (.open, true): Pill("Draft", systemImage: "pencil", color: Theme.textTertiary)
            case (.open, false): Pill("Open", systemImage: "arrow.triangle.pull", color: Theme.success)
            case (.merged, _): Pill("Merged", systemImage: "arrow.triangle.merge", color: Theme.info)
            case (.closed, _): Pill("Closed", systemImage: "xmark", color: Theme.danger)
            }
        }
        // A shrinkable pill grows back after the header's repository name took its share, which pushes the buttons
        // out of a narrow pane (BF-05).
        .fixedSize()
    }
}

struct ReviewStatePill: View {
    let state: String

    var body: some View {
        switch state {
        case "APPROVED": Pill("Approved", systemImage: "checkmark", color: Theme.success)
        case "CHANGES_REQUESTED": Pill("Changes requested", systemImage: "arrow.uturn.backward", color: Theme.danger)
        case "DISMISSED": Pill("Dismissed", color: Theme.textTertiary)
        case "PENDING": Pill("Pending", color: Theme.textTertiary)
        default: Pill("Commented", systemImage: "text.bubble", color: Theme.info)
        }
    }
}

struct BranchChip: View {
    let name: String

    var body: some View {
        CappedWidth(maxWidth: 260) {
            Text(name)
                .font(.caption.monospaced())
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Theme.sunken, in: .capsule)
        }
        .help(name)
    }
}

struct ChangeTypeBadge: View {
    let changeType: String

    var body: some View {
        let (letter, color): (String, Color) = switch changeType {
        case "ADDED": ("A", Theme.success)
        case "DELETED": ("D", Theme.danger)
        case "RENAMED", "COPIED": ("R", Theme.info)
        // git's letter for a file in conflict (M7).
        case "CONFLICTED": ("U", Theme.danger)
        default: ("M", Theme.warning)
        }
        Text(letter)
            .font(.caption2.weight(.bold).monospaced())
            .foregroundStyle(color)
            .frame(width: 18, height: 18)
            .background(color.opacity(0.14), in: .rect(cornerRadius: 4, style: .continuous))
            .help(changeType.capitalized)
            .accessibilityLabel(changeType.capitalized)
    }
}

struct CheckOutcomeIcon: View {
    let outcome: PullRequestDetail.Check.Outcome

    var body: some View {
        let (symbol, color, label): (String, Color, String) = switch outcome {
        case .success: ("checkmark.circle.fill", Theme.success, "Passed")
        case .failure: ("xmark.circle.fill", Theme.danger, "Failed")
        case .pending: ("clock.fill", Theme.warning, "Pending")
        case .neutral: ("minus.circle.fill", Theme.textTertiary, "Neutral")
        case .skipped: ("arrow.uturn.right.circle", Theme.textTertiary, "Skipped")
        }
        Image(systemName: symbol)
            .foregroundStyle(color)
            .accessibilityLabel(label)
    }
}

/// The review threads, by who started them (M9): people's, then Copilot's, then other apps'. A bot's resolved and
/// outdated threads start folded, and Copilot's show how much it thinks they matter.
struct ReviewThreadsCard: View {
    let detail: PullRequestDetail
    /// Nil in snapshots, which hides Apply Suggestions.
    var store: PullRequestStore?
    /// The groups whose settled threads are unfolded.
    @State private var unfolded: Set<ThreadAuthor> = []
    @State private var showsApply = false

    var body: some View {
        let groups = ThreadGroup.make(detail.threads)
        let suggestions = detail.viewerCanApplySuggestion ? ReviewSuggestion.applicable(in: detail.threads) : []
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Review threads").font(Theme.heading(17)).foregroundStyle(Theme.text)
                    Text("\(detail.threadCount)").font(Theme.heading(17)).foregroundStyle(Theme.textTertiary)
                    Spacer()
                    let open = detail.threads.filter { !$0.isResolved }.count
                    Text("\(open) unresolved").font(.caption).foregroundStyle(Theme.textTertiary)
                    if store != nil, !suggestions.isEmpty {
                        Button(suggestions.count == 1 ? "Apply Suggestion…" : "Apply \(suggestions.count) Suggestions…") {
                            showsApply = true
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .help("Commit review suggestions to the pull request's branch")
                    }
                }
                // People's threads alone need no heading.
                let titled = groups.contains { $0.author != .people }
                ForEach(groups) { group in
                    if titled {
                        Text("\(Self.title(group.author)) · \(group.threads.count + group.settled.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.top, 4)
                    }
                    ForEach(group.threads) { thread in
                        ThreadSummaryRow(thread: thread)
                    }
                    if !group.settled.isEmpty {
                        let isUnfolded = unfolded.contains(group.author)
                        Button {
                            if isUnfolded {
                                unfolded.remove(group.author)
                            } else {
                                unfolded.insert(group.author)
                            }
                        } label: {
                            Label(
                                "\(group.settled.count) resolved or outdated",
                                systemImage: isUnfolded ? "chevron.down" : "chevron.right"
                            )
                            .font(.caption)
                            .foregroundStyle(Theme.accentStrong)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(isUnfolded ? "Expanded" : "Collapsed")
                        if isUnfolded {
                            ForEach(group.settled) { thread in
                                ThreadSummaryRow(thread: thread)
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showsApply) {
            if let store {
                ApplySuggestionsSheet(store: store, suggestions: suggestions) { showsApply = false }
            }
        }
    }

    static func title(_ author: ThreadAuthor) -> String {
        switch author {
        case .people: "People"
        case .copilot: "Copilot"
        case .bots: "Other bots"
        }
    }
}

/// One review thread in the overview: where it is, its state, and its first comment.
struct ThreadSummaryRow: View {
    let thread: PullRequestDetail.ReviewThread

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(thread.line.map { "\(thread.path):\($0)" } ?? thread.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                if let severity = thread.copilotSeverity {
                    CopilotSeverityPill(severity: severity)
                }
                if thread.isResolved { Pill("Resolved", color: Theme.success) }
                if thread.isOutdated { Pill("Outdated", color: Theme.textTertiary) }
            }
            if let first = thread.comments.first {
                Text("@\(first.author ?? "ghost"): \(first.body)")
                    .font(.callout)
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
            }
            if thread.comments.count > 1 {
                Text("\(thread.comments.count - 1) more \(thread.comments.count == 2 ? "reply" : "replies")")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

/// How much Copilot's code review thinks its comment matters.
struct CopilotSeverityPill: View {
    let severity: PullRequestDetail.CopilotSeverity

    var body: some View {
        switch severity {
        case .high: Pill("High", color: Theme.danger).help("Copilot rates this high severity")
        case .medium: Pill("Medium", color: Theme.warning).help("Copilot rates this medium severity")
        case .low: Pill("Low", color: Theme.textTertiary).help("Copilot rates this low severity")
        }
    }
}
