import AppState
import GitEngine
import GitHubAPI
import SwiftUI

/// Branch clean-up (M8): the local branches whose pull request was merged or closed, those that can go and those kept
/// with why. The sheet is the confirmation: it shows the command Delete runs, and afterwards how to make each branch
/// again.
struct BranchCleanupSheet: View {
    @State private var store: BranchCleanupStore
    let done: () -> Void

    init(store: BranchCleanupStore, done: @escaping () -> Void) {
        _store = State(initialValue: store)
        self.done = done
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Clean Up Branches")
                .font(Theme.heading(20))
                .foregroundStyle(Theme.text)
            content
        }
        .padding(24)
        .frame(width: 620)
        .background(Theme.canvas)
        .task {
            if store.state == .looking {
                await store.load()
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch store.state {
        case .looking, .deleting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(store.state == .looking ? "Looking up the branches' pull requests…" : "Deleting…")
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, minHeight: 80)
            if store.state == .looking {
                buttons { Button("Cancel", action: done).keyboardShortcut(.cancelAction) }
            }
        case .ready(let branches):
            ready(branches)
        case .done(let deleted, let left, let problem):
            finished(deleted, left: left, problem: problem)
        case .failed(let message):
            ProblemNote(message: message, command: nil)
            buttons { Button("Close", action: done).keyboardShortcut(.cancelAction) }
        }
    }

    @ViewBuilder private func ready(_ branches: [CleanupBranch]) -> some View {
        let deletable = branches.filter { $0.verdict == .deletable }
        let kept = branches.filter { $0.verdict != .deletable }
        if branches.isEmpty {
            Text("No local branch has a merged or closed pull request.")
                .foregroundStyle(Theme.textSecondary)
            buttons { Button("Done", action: done).keyboardShortcut(.defaultAction) }
        } else {
            Text("Local branches whose pull request was merged or closed. They're checked against the pull request, not the base branch, so squash-merged ones count.")
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !deletable.isEmpty {
                        CleanupHeading(title: "Can be deleted", count: deletable.count)
                        ForEach(deletable) { branch in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Toggle("Delete \(branch.name)", isOn: Binding(get: { store.chosen.contains(branch.name) }, set: { isOn in
                                    if isOn {
                                        store.chosen.insert(branch.name)
                                    } else {
                                        store.chosen.remove(branch.name)
                                    }
                                }))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                CleanupRow(branch: branch)
                            }
                        }
                    }
                    if !kept.isEmpty {
                        CleanupHeading(title: "Kept", count: kept.count)
                        ForEach(kept) { CleanupRow(branch: $0) }
                    }
                }
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)
            if let command = store.deleteCommand {
                CommandChip(command)
            }
            buttons {
                Button("Cancel", action: done)
                    .keyboardShortcut(.cancelAction)
                if !deletable.isEmpty {
                    let count = store.toDelete.count
                    Button(count == 1 ? "Delete 1 Branch" : "Delete \(count) Branches", role: .destructive) {
                        Task { await store.delete() }
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.danger)
                    .disabled(count == 0)
                }
            }
        }
    }

    @ViewBuilder private func finished(_ deleted: [DeletedBranch], left: [String], problem: String?) -> some View {
        if let problem {
            ProblemNote(message: "Git couldn't delete every branch: \(problem)", command: nil)
        }
        if !deleted.isEmpty {
            Text(deleted.count == 1 ? "Deleted 1 branch. To make it again:" : "Deleted \(deleted.count) branches. To make one again:")
                .foregroundStyle(Theme.textSecondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(deleted) { CommandChip($0.restoreCommand) }
                }
            }
            .frame(maxHeight: 280)
            .fixedSize(horizontal: false, vertical: true)
        }
        if !left.isEmpty {
            Text("Left alone: \(left.joined(separator: ", ")). They changed or were checked out after they were listed, or git refused them.")
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        buttons { Button("Done", action: done).keyboardShortcut(.defaultAction) }
    }

    private func buttons(@ViewBuilder _ content: () -> some View) -> some View {
        HStack {
            Spacer()
            content()
        }
    }
}

struct CleanupHeading: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.text)
            Text("\(count)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct CleanupRow: View {
    let branch: CleanupBranch

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(branch.name)
                    .font(.body.monospaced())
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Pill(Self.state(branch.pullRequest), systemImage: branch.pullRequest.state == .merged ? "arrow.triangle.merge" : "xmark.circle",
                     color: branch.pullRequest.state == .merged ? Theme.accentStrong : Theme.textTertiary)
                    .fixedSize()
                Spacer(minLength: 8)
                Text(branch.commit.prefix(7))
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textTertiary)
            }
            Text(Self.detail(branch))
                .font(.caption)
                .foregroundStyle(branch.verdict == .deletable ? Theme.textTertiary : Theme.warning)
                .lineLimit(1)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    /// "#118 merged".
    static func state(_ pullRequest: BranchPullRequest) -> String {
        "#\(pullRequest.number) \(pullRequest.state == .merged ? "merged" : "closed")"
    }

    /// The pull request's title, or why the branch is kept.
    static func detail(_ branch: CleanupBranch) -> String {
        switch branch.verdict {
        case .deletable: branch.isOnGitHub ? "\(branch.pullRequest.title) · still on GitHub, so not ticked" : branch.pullRequest.title
        case .current: "Checked out here"
        case .checkedOut(let path): "Checked out in \((path as NSString).abbreviatingWithTildeInPath)"
        case .hasNewerCommits: "Has commits its pull request doesn't have"
        case .unknownLastCommit: "Its pull request's last commit isn't in this clone, so it can't be checked; fetch, then try again"
        }
    }
}
