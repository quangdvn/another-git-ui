import AppState
import GitHubAPI
import SwiftUI

/// An Actions job log: the last lines, since logs can run to megabytes.
struct JobLogView: View {
    static let lineLimit = 3000

    let store: PullRequestStore
    let check: PullRequestDetail.Check
    let close: () -> Void
    @State private var text: String?
    @State private var error: String?
    @State private var omitted = 0
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                CheckOutcomeIcon(outcome: check.outcome)
                Text(check.name)
                    .font(Theme.heading(17))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer()
                if let url = check.url {
                    Button("Open on GitHub") { openURL(url) }
                        .buttonStyle(.glass)
                }
                if let text {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    .buttonStyle(.glass)
                }
                Button("Done", action: close)
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accentStrong)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Rectangle().fill(Theme.border).frame(height: 1)
            if let error {
                ProblemNote(message: error, command: nil)
                    .padding(16)
                Spacer()
            } else if let text {
                ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 4) {
                        if omitted > 0 {
                            Text("\(omitted) earlier lines aren't shown.")
                                .font(.caption)
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Text(text)
                            .font(.caption.monospaced())
                            .foregroundStyle(Theme.text)
                            .textSelection(.enabled)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .background(Theme.sunken)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .background(Theme.canvas)
        .task {
            do {
                let lines = try await store.jobLog(for: check).split(separator: "\n", omittingEmptySubsequences: false)
                omitted = max(0, lines.count - Self.lineLimit)
                text = lines.suffix(Self.lineLimit).joined(separator: "\n")
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// Confirms a merge: the method (only those the repository allows), the merge state, and auto-merge.
struct MergeSheet: View {
    let store: PullRequestStore
    let close: () -> Void
    @State private var method: PullRequestDetail.MergeMethod = .squash
    @State private var isWorking = false

    var body: some View {
        let detail = store.detail
        VStack(alignment: .leading, spacing: 14) {
            Text("Merge pull request")
                .font(Theme.heading(20))
                .foregroundStyle(Theme.text)
            if let detail {
                Text("#\(detail.number) \(detail.title)")
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    BranchChip(name: detail.headRef)
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.textTertiary)
                    BranchChip(name: detail.baseRef)
                }
                MergeStateNote(status: detail.mergeStateStatus)
                if detail.mergeStateStatus == "BLOCKED", detail.viewerCanMergeAsAdmin {
                    Label("As an admin, you can merge anyway. This bypasses the branch's rules.", systemImage: "exclamationmark.shield")
                        .font(.callout)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Picker("Method", selection: $method) {
                    ForEach(detail.allowedMergeMethods, id: \.self) { method in
                        Text(Self.title(method)).tag(method)
                    }
                }
                .pickerStyle(.radioGroup)
                if let error = store.actionError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if detail.autoMergeEnabled, detail.viewerCanDisableAutoMerge {
                        Button("Disable Auto-Merge") { run { await store.setAutoMerge(false, method: method) } }
                            .buttonStyle(.glass)
                    } else if detail.autoMergeAllowed, detail.viewerCanEnableAutoMerge, detail.mergeStateStatus != "CLEAN" {
                        Button("Enable Auto-Merge") { run { await store.setAutoMerge(true, method: method) } }
                            .buttonStyle(.glass)
                            .help("Merge automatically once required reviews and checks pass")
                    }
                    Spacer()
                    Button("Cancel", action: close)
                        .buttonStyle(.glass)
                        .keyboardShortcut(.cancelAction)
                    Button("Confirm \(Self.title(method))") { run { await store.merge(method) } }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accentStrong)
                        .disabled(isWorking || !detail.canMergeNow || !detail.allowedMergeMethods.contains(method))
                }
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(Theme.canvas)
        .onAppear {
            if let detail {
                method = detail.defaultMergeMethod.flatMap { detail.allowedMergeMethods.contains($0) ? $0 : nil }
                    ?? detail.allowedMergeMethods.first ?? .squash
            }
        }
    }

    private func run(_ action: @escaping () async -> Bool) {
        Task {
            isWorking = true
            defer { isWorking = false }
            if await action() {
                close()
            }
        }
    }

    static func title(_ method: PullRequestDetail.MergeMethod) -> String {
        switch method {
        case .merge: "Merge commit"
        case .squash: "Squash and merge"
        case .rebase: "Rebase and merge"
        }
    }
}

/// What `mergeStateStatus` means for the person about to merge.
struct MergeStateNote: View {
    let status: String

    var body: some View {
        let (icon, color, text): (String, Color, String) = switch status {
        case "CLEAN": ("checkmark.circle.fill", Theme.success, "Ready to merge.")
        case "BLOCKED": ("hand.raised.fill", Theme.warning, "Blocked by required reviews or checks.")
        case "BEHIND": ("arrow.down.circle", Theme.warning, "The branch is behind its base; update it first if the base requires it.")
        case "DIRTY": ("exclamationmark.triangle.fill", Theme.danger, "There are conflicts to resolve before merging.")
        case "UNSTABLE": ("exclamationmark.circle", Theme.warning, "Some checks failed or are still running.")
        case "HAS_HOOKS": ("checkmark.circle", Theme.success, "Ready to merge; pre-receive hooks will run.")
        default: ("questionmark.circle", Theme.textTertiary, "GitHub is still working out whether this can merge.")
        }
        Label(text, systemImage: icon)
            .foregroundStyle(color)
            .font(.callout)
    }
}
