import AppKit
import AppState
import GitEngine
import SwiftUI

/// Release notes for a comparison's range (M8), as Markdown to copy. Nothing is published.
struct ReleaseNotesSheet: View {
    let store: CompareStore
    let gitHub: GitHubRepository?
    let done: () -> Void
    @State private var notes: ReleaseNotes?
    @State private var error: String?
    @State private var copied = false

    /// `notes`, when they're already read, show at once.
    init(store: CompareStore, gitHub: GitHubRepository?, notes: ReleaseNotes? = nil, done: @escaping () -> Void) {
        self.store = store
        self.gitHub = gitHub
        self.done = done
        _notes = State(initialValue: notes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Release Notes")
                .font(Theme.heading(20))
                .foregroundStyle(Theme.text)
            if let notes {
                Text("The head's pull requests and commits the base lacks, by Conventional Commit type, as Markdown.")
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    Text(notes.markdown)
                        .font(.callout.monospaced())
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(height: 380)
                .background(Theme.surface, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                HStack {
                    Text(notes.entries.count == 1 ? "1 entry" : "\(notes.entries.count) entries")
                        .font(.callout)
                        .foregroundStyle(Theme.textTertiary)
                    Spacer()
                    Button("Done", action: done)
                        .keyboardShortcut(.cancelAction)
                    Button(copied ? "Copied" : "Copy Markdown", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(notes.markdown, forType: .string)
                        copied = true
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accentStrong)
                    .keyboardShortcut(.defaultAction)
                }
            } else if let error {
                ProblemNote(message: error, command: nil)
                HStack {
                    Spacer()
                    Button("Close", action: done)
                        .keyboardShortcut(.cancelAction)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .padding(24)
        .frame(width: 680)
        .background(Theme.canvas)
        .task {
            guard notes == nil else { return }
            do {
                notes = try await store.releaseNotes(gitHub: gitHub)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
