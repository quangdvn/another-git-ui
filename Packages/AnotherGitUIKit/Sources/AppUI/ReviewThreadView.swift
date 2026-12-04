import AppState
import GitHubAPI
import SwiftUI

/// A review thread inside the diff: its comments, a reply box and Resolve.
struct ReviewThreadView: View {
    let thread: PullRequestDetail.ReviewThread
    /// Nil in snapshots, which hides the actions.
    let store: PullRequestStore?
    @State private var reply = ""
    @State private var isExpanded: Bool
    @State private var isSending = false

    init(thread: PullRequestDetail.ReviewThread, store: PullRequestStore?) {
        self.thread = thread
        self.store = store
        // A bot's outdated thread starts folded too (M9).
        _isExpanded = State(initialValue: !thread.isResolved && !thread.isSettledBotThread)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "text.bubble")
                    .foregroundStyle(Theme.accent)
                Text(thread.comments.count == 1 ? "1 comment" : "\(thread.comments.count) comments")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                if let severity = thread.copilotSeverity {
                    CopilotSeverityPill(severity: severity)
                }
                if thread.isOutdated {
                    Pill("Outdated", color: Theme.textTertiary)
                }
                if thread.isResolved {
                    Pill("Resolved", systemImage: "checkmark", color: Theme.success)
                }
                Spacer()
                // A folded thread can always be opened, whatever changed since it folded.
                if !isExpanded || thread.isResolved || thread.isSettledBotThread {
                    Button(isExpanded ? "Hide" : "Show") { isExpanded.toggle() }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(Theme.accentStrong)
                }
                if thread.viewerCanResolve, let store {
                    Button(thread.isResolved ? "Unresolve" : "Resolve") {
                        Task { await store.setResolved(thread.id, !thread.isResolved) }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
            }
            if isExpanded {
                ForEach(thread.comments) { comment in
                    CommentView(comment: comment)
                }
                if thread.viewerCanReply, let store {
                    HStack(alignment: .bottom, spacing: 8) {
                        TextField("Reply…", text: $reply, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(1...6)
                        Button(store.detail?.pendingReviewID == nil ? "Reply" : "Add to review") {
                            Task { await send(store) }
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accentStrong)
                        .disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
                    }
                }
            }
        }
        .padding(12)
        .background(Theme.surface, in: .rect(cornerRadius: Theme.controlRadius + 2, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.controlRadius + 2, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        }
        .padding(.leading, LineNumber.width * 2 + 16)
        .padding(.trailing, 16)
        .padding(.vertical, 8)
        // The view outlives Resolve and Unresolve, as the diff keeps it by the thread's ID: it folds and unfolds with them.
        .onChange(of: thread.isResolved) { _, isResolved in
            isExpanded = !isResolved && !thread.isSettledBotThread
        }
    }

    private func send(_ store: PullRequestStore) async {
        isSending = true
        defer { isSending = false }
        if await store.reply(to: thread.id, body: reply) {
            reply = ""
        }
    }
}

struct CommentView: View {
    let comment: PullRequestDetail.Comment

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Avatar(url: comment.authorAvatarURL, login: comment.author ?? "ghost", size: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(comment.author.map { "@\($0)" } ?? "ghost")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text(comment.createdAt.formatted(.relative(presentation: .named)))
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
                Text(Self.markdown(comment.body))
                    .font(.callout)
                    .foregroundStyle(Theme.text)
                    .tint(Theme.accentStrong)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Inline Markdown (bold, italics, code, links), keeping line breaks. Block syntax shows as plain text.
    static func markdown(_ body: String) -> AttributedString {
        (try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(body)
    }
}
