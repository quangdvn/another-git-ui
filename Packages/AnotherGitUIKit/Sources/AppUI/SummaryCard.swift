import AppKit
import AppState
import Summaries
import SwiftUI

/// "Explain": the summary in a card, with its progress while Apple Intelligence reads the change.
struct SummaryCard: View {
    let store: SummaryStore

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                    Text("Summary")
                        .font(Theme.heading(17))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    if case .done(let text, _) = store.state {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(text, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help("Copy the summary")
                        .accessibilityLabel("Copy the summary")
                        Button(action: store.startFresh) {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .help("Write it again")
                        .accessibilityLabel("Write the summary again")
                    }
                }
                content
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch store.state {
        case .idle:
            EmptyView()
        case .working(let progress):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(Self.describe(progress))
                    .font(.callout)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button("Cancel", action: store.cancel)
                    .buttonStyle(.glass)
            }
        case .done(let text, let author):
            SummaryText(text: text)
            Text("Written by \(author). It can be wrong, so check it against the diff.")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
        case .failed(let message):
            Text(message)
                .font(.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try Again", action: store.start)
                .buttonStyle(.glass)
        }
    }

    /// One request for a change of a file or none; for several files, how many have been read, then the summary.
    static func describe(_ progress: SummaryProgress) -> String {
        if progress.total <= 1 {
            return "Reading the changes…"
        }
        let files = progress.total - 1
        return progress.done < files ? "Read \(progress.done) of \(files) files…" : "Putting it together…"
    }
}

/// The model's answer: a sentence, then "- " bullets. Inline Markdown (code, bold) is kept, and "Check:" bullets
/// stand out.
struct SummaryText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                if line.hasPrefix("- ") {
                    let item = String(line.dropFirst(2))
                    let isCheck = item.hasPrefix("Check:")
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if isCheck {
                            Image(systemName: "exclamationmark.circle")
                                .foregroundStyle(Theme.warning)
                                .accessibilityLabel("Worth checking")
                        } else {
                            Text("•").foregroundStyle(Theme.textTertiary)
                        }
                        Text(Self.markdown(item))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(Self.markdown(line))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.callout)
        .foregroundStyle(Theme.text)
        .textSelection(.enabled)
    }

    private var lines: [String] {
        text.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    static func markdown(_ line: String) -> AttributedString {
        (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(line)
    }
}
