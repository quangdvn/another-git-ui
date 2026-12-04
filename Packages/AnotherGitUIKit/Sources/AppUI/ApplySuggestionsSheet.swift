import AppState
import GitHubAPI
import SwiftUI

/// Commits review suggestions to the pull request's branch in one commit, then resolves their threads (M9). None starts
/// chosen: as on github.com, each suggestion is the reviewer's to pick.
struct ApplySuggestionsSheet: View {
    let store: PullRequestStore
    let suggestions: [ReviewSuggestion]
    let close: () -> Void
    /// The chosen suggestions' IDs.
    @State private var chosen: Set<String> = []
    @State private var headline = "Apply suggestions from code review"
    @State private var isWorking = false
    @State private var listHeight: CGFloat = 0

    static let maxListHeight: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Apply suggestions")
                    .font(Theme.heading(20))
                    .foregroundStyle(Theme.text)
                Spacer()
                let all = Self.selectAll(suggestions)
                Button("Select All") {
                    chosen.formUnion(all)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(all.isSubset(of: chosen))
                .help("Choose every suggestion that changes lines no other one does")
            }
            if let detail = store.detail {
                HStack(spacing: 6) {
                    Text(picked.count == 1 ? "Commits it to" : "Commits them to")
                        .foregroundStyle(Theme.textSecondary)
                    BranchChip(name: detail.headRef)
                    Text(picked.count == 1 ? "and resolves its thread." : "in one commit, then resolves their threads.")
                        .foregroundStyle(Theme.textSecondary)
                }
                .font(.callout)
            }
            // Sized to the suggestions up to a cap, so a long list never sets the window's minimum height.
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(suggestions) { suggestion in
                        SuggestionChoice(
                            suggestion: suggestion, isChosen: chosen.contains(suggestion.id), isBlocked: isBlocked(suggestion)
                        ) {
                            toggle(suggestion)
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(listHeight, Self.maxListHeight))
            TextField("Commit message", text: $headline)
                .textFieldStyle(.roundedBorder)
            if let error = store.actionError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
                    .lineLimit(4)
            }
            HStack {
                Spacer()
                Button("Cancel", action: close)
                    .keyboardShortcut(.cancelAction)
                Button(picked.count == 1 ? "Commit 1 Suggestion" : "Commit \(picked.count) Suggestions") {
                    commit()
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accentStrong)
                .disabled(isWorking || picked.isEmpty || headline.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(Theme.canvas)
    }

    /// Every suggestion that changes lines no other one does. Of two on the same lines, such as a suggestion and a
    /// reviewer's later revision of it, neither is chosen for the reviewer.
    static func selectAll(_ suggestions: [ReviewSuggestion]) -> Set<String> {
        Set(suggestions.filter { suggestion in !suggestions.contains { $0.id != suggestion.id && $0.overlaps(suggestion) } }.map(\.id))
    }

    /// The chosen suggestions still listed: a reload after a refused commit can drop one that went out of date.
    private var picked: [ReviewSuggestion] {
        suggestions.filter { chosen.contains($0.id) }
    }

    /// Two suggestions on the same lines can't go in one commit.
    private func isBlocked(_ suggestion: ReviewSuggestion) -> Bool {
        !chosen.contains(suggestion.id) && suggestions.contains { chosen.contains($0.id) && $0.overlaps(suggestion) }
    }

    private func toggle(_ suggestion: ReviewSuggestion) {
        if chosen.contains(suggestion.id) {
            chosen.remove(suggestion.id)
        } else if !isBlocked(suggestion) {
            chosen.insert(suggestion.id)
        }
    }

    private func commit() {
        let picked = picked
        Task {
            isWorking = true
            defer { isWorking = false }
            if await store.applySuggestions(picked, headline: headline.trimmingCharacters(in: .whitespaces)) {
                close()
            }
        }
    }
}

/// One suggestion to choose: where, whose, and the lines it puts there.
struct SuggestionChoice: View {
    let suggestion: ReviewSuggestion
    let isChosen: Bool
    /// Another chosen suggestion changes the same lines.
    let isBlocked: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle(isOn: Binding(get: { isChosen }, set: { _ in toggle() })) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(isBlocked)
                .accessibilityLabel("\(suggestion.path), \(Self.lines(suggestion.lines))")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(suggestion.path):\(Self.lines(suggestion.lines))")
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    if let severity = suggestion.copilotSeverity {
                        CopilotSeverityPill(severity: severity)
                    }
                    Text("@\(suggestion.author ?? "ghost")")
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                }
                // The whole replacement: what shows is what's committed.
                Text(suggestion.replacement.isEmpty ? "Removes the lines." : suggestion.replacement.joined(separator: "\n"))
                    .font(Theme.code)
                    .foregroundStyle(suggestion.replacement.isEmpty ? Theme.textSecondary : Theme.text)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.success.opacity(0.10), in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
                if isBlocked {
                    Text("Changes the same lines as another chosen suggestion.")
                        .font(.caption)
                        .foregroundStyle(Theme.warning)
                }
            }
        }
        .opacity(isBlocked ? 0.6 : 1)
    }

    static func lines(_ lines: ClosedRange<Int>) -> String {
        lines.count == 1 ? "\(lines.lowerBound)" : "\(lines.lowerBound)–\(lines.upperBound)"
    }
}
