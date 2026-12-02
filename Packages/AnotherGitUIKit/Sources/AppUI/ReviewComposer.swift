import AppState
import Diff
import GitHubAPI
import SwiftUI

/// Where a new review comment goes: a file, a diff line, and the side its number belongs to.
struct ComposerTarget: Hashable {
    var path: String
    var lineID: Int
    /// `LEFT` comments on the old file (deletions), `RIGHT` on the new one.
    var side: String
    var number: Int

    init?(path: String, line: DiffLine, side: String) {
        guard let number = side == "LEFT" ? line.oldLine : line.newLine else { return nil }
        self.path = path
        self.lineID = line.id
        self.side = side
        self.number = number
    }

    /// The natural side for a unified-diff line: deletions only exist on the left.
    static func unified(path: String, line: DiffLine) -> ComposerTarget? {
        ComposerTarget(path: path, line: line, side: line.kind == .deletion ? "LEFT" : "RIGHT")
    }
}

/// An inline box for a new review comment, with a suggestion shortcut.
struct CommentComposer: View {
    let target: ComposerTarget
    let lineText: String
    let store: PullRequestStore
    let close: () -> Void
    @State private var text = ""
    @State private var isSending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Comment on line \(target.number)\(target.side == "LEFT" ? " of the old file" : "")")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
            TextEditor(text: $text)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 70)
                .padding(6)
                .background(Theme.sunken, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
            HStack(spacing: 8) {
                Button("Suggest a Change") {
                    text += (text.isEmpty ? "" : "\n") + Suggestion.block([lineText])
                }
                .buttonStyle(.glass)
                .disabled(target.side == "LEFT")
                .help("Propose new text for this line; the author can apply it from GitHub")
                Spacer()
                Button("Cancel", action: close)
                    .buttonStyle(.glass)
                Button(store.detail?.pendingReviewID == nil ? "Start a Review" : "Add Review Comment") {
                    Task { await send() }
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accentStrong)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
            }
        }
        .padding(12)
        .background(Theme.surface, in: .rect(cornerRadius: Theme.controlRadius + 2, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.controlRadius + 2, style: .continuous)
                .strokeBorder(Theme.accent.opacity(0.5), lineWidth: 1)
        }
        .padding(.leading, LineNumber.width * 2 + 16)
        .padding(.trailing, 16)
        .padding(.vertical, 8)
    }

    private func send() async {
        isSending = true
        defer { isSending = false }
        if await store.addComment(path: target.path, line: target.number, side: target.side, body: text) {
            close()
        }
    }
}

/// The pending review's status, and the button that finishes the review.
struct ReviewBar: View {
    let store: PullRequestStore
    @State private var isFinishing = false

    var body: some View {
        let pending = store.detail?.pendingReviewID != nil
        HStack(spacing: 10) {
            if pending, let detail = store.detail {
                Image(systemName: "text.badge.checkmark")
                    .foregroundStyle(Theme.accent)
                Text("Pending review · \(detail.pendingCommentCount == 1 ? "1 comment" : "\(detail.pendingCommentCount) comments")")
                    .foregroundStyle(Theme.text)
                Text("Only you can see these until you submit.")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            Button(pending ? "Finish Review…" : "Review…") { isFinishing = true }
                .buttonStyle(.glassProminent)
                .tint(Theme.accentStrong)
                .disabled(store.detail == nil)
                .popover(isPresented: $isFinishing, arrowEdge: .bottom) {
                    FinishReviewForm(store: store) { isFinishing = false }
                }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(pending ? Theme.accent.opacity(0.08) : .clear)
    }
}

struct FinishReviewForm: View {
    let store: PullRequestStore
    let close: () -> Void
    @State private var summary = ""
    @State private var event: ReviewEvent = .comment
    @State private var isSending = false

    var body: some View {
        let isAuthor = store.detail?.viewerDidAuthor ?? false
        let pending = store.detail?.pendingReviewID != nil
        VStack(alignment: .leading, spacing: 12) {
            Text("Finish your review")
                .font(Theme.heading(17))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            TextEditor(text: $summary)
                .font(.callout)
                .scrollContentBackground(.hidden)
                .frame(width: 360, height: 100)
                .overlay(alignment: .topLeading) {
                    if summary.isEmpty {
                        // Where the editor puts the first character: its text container's 5 pt line padding.
                        Text("Leave a comment")
                            .font(.callout)
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Review comment")
                .padding(6)
                .background(Theme.sunken, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
            Picker("Review", selection: $event) {
                Text("Comment").tag(ReviewEvent.comment)
                Text("Approve").tag(ReviewEvent.approve).selectionDisabled(isAuthor)
                Text("Request changes").tag(ReviewEvent.requestChanges).selectionDisabled(isAuthor)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            if isAuthor {
                Text("Authors can't approve or request changes on their own pull request.")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            if let error = store.actionError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if pending {
                    Button("Discard Review", role: .destructive) {
                        Task {
                            await store.discardReview()
                            close()
                        }
                    }
                    .buttonStyle(.glass)
                }
                Spacer()
                Button("Cancel", action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Submit Review") {
                    Task { await submit() }
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accentStrong)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(isSending || (!pending && event == .comment && summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }
        .padding(16)
        .frame(width: 400)
        // The popover reads as one titled group, so VoiceOver says what it's for (BF-14).
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Finish your review")
    }

    private func submit() async {
        isSending = true
        defer { isSending = false }
        if await store.submitReview(event, body: summary) {
            close()
        }
    }
}
