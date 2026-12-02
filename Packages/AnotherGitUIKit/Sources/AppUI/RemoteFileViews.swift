import AppState
import GitEngine
import GitHubAPI
import Highlight
import SwiftUI

/// A file's history or blame from GitHub, for a pull request without a local clone.
enum RemoteFileRequest: Identifiable, Hashable {
    case history(path: String, head: String)
    case blame(path: String, head: String)

    /// Only the file items: GitHub has no line-range history.
    init?(_ request: HistoryRequest, head: String) {
        switch request {
        case .file(let path): self = .history(path: path, head: head)
        case .blame(let path): self = .blame(path: path, head: head)
        case .hunk, .line: return nil
        }
    }

    var id: Self { self }
}

struct RemoteFileSheet: View {
    let request: RemoteFileRequest
    let store: PullRequestStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch request {
        case .history(let path, let head):
            RemoteHistoryView(path: path, head: head, store: store) { dismiss() }
        case .blame(let path, let head):
            RemoteBlameView(path: path, head: head, store: store) { dismiss() }
        }
    }
}

/// A sheet's title row: what it shows, for which file, and Done.
struct SheetHeader: View {
    let systemImage: String
    let title: String
    let path: String
    let isLoading: Bool
    let done: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(Theme.accentStrong)
            Text(title)
                .font(Theme.heading(16))
                .foregroundStyle(Theme.text)
            Text(path)
                .font(.callout.monospaced())
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if isLoading {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button("Done", action: done)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

/// The commits that changed a file, newest first, as GitHub lists them from the pull request's head.
struct RemoteHistoryView: View {
    let path: String
    let head: String
    let store: PullRequestStore
    let done: () -> Void
    @State private var commits: [RemoteCommit]?
    @State private var error: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(systemImage: "clock.arrow.circlepath", title: "History of", path: path, isLoading: commits == nil && error == nil, done: done)
            Rectangle().fill(Theme.border).frame(height: 1)
            if let error {
                ProblemNote(message: error, command: nil)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let commits {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(commits) { commit in
                            RemoteCommitRow(commit: commit) { openURL($0) }
                        }
                    }
                    .padding(.vertical, 8)
                }
            } else {
                Spacer()
            }
        }
        .frame(minWidth: 640, idealWidth: 760, minHeight: 480, idealHeight: 620)
        .background(Theme.canvas)
        .task {
            do {
                commits = try await store.fileHistory(path, at: head)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct RemoteCommitRow: View {
    let commit: RemoteCommit
    let openURL: (URL) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(commit.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text("\(commit.id.prefix(7)) · \(commit.authorName) · \(commit.authoredDate.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            if let pullRequest = commit.pullRequest {
                Button(BlameLineRow.number(pullRequest)) { openURL(pullRequest.url) }
                    .buttonStyle(.link)
                    .help(pullRequest.title)
            }
            Button("Open on GitHub") { openURL(commit.url) }
                .buttonStyle(.link)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }
}

/// A file's blame as GitHub computes it at the pull request's head, in the same rows as a local blame.
struct RemoteBlameView: View {
    let path: String
    let head: String
    let store: PullRequestStore
    let done: () -> Void
    @State private var blame: RemoteBlame?
    @State private var tokens: [[SyntaxToken]] = []
    @State private var error: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(systemImage: "person.text.rectangle", title: "Blame of", path: path, isLoading: blame == nil && error == nil, done: done)
            Rectangle().fill(Theme.border).frame(height: 1)
            if let error {
                ProblemNote(message: error, command: nil)
                    .padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let blame {
                if blame.text == nil {
                    Text("GitHub doesn't return the text of binary or very large files.")
                        .foregroundStyle(Theme.textSecondary)
                        .padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    ScrollView {
                        BlameLines(lines: blame.lines, owners: blame.owners(path: path), ages: blame.ages, pullRequests: blame.pullRequests,
                                   tokens: tokens, currentPath: path) { openURL($0) }
                            .padding(.vertical, 8)
                    }
                }
            } else {
                Spacer()
            }
        }
        .frame(minWidth: 900, idealWidth: 1040, minHeight: 600, idealHeight: 760)
        .background(Theme.canvas)
        .task {
            do {
                let blame = try await store.blame(path, at: head)
                self.blame = blame
                if let language = SyntaxLanguage(path: path), let text = blame.text {
                    tokens = await SyntaxHighlighter.shared.highlight(text, as: language)
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

extension RemoteBlame {
    /// The text as lines, without line endings.
    var lines: [String] {
        guard let text else { return [] }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }).map(String.init)
        if lines.last == "" {
            lines.removeLast()
        }
        return lines
    }

    /// Each line's range, in the shape a local blame has.
    func owners(path: String) -> [BlameRun?] {
        var owners = [BlameRun?](repeating: nil, count: lines.count)
        for range in ranges {
            let commit = BlameCommit(id: range.commit.id, authorName: range.commit.authorName, authorEmail: "", authorDate: range.commit.authoredDate,
                                     committerDate: range.commit.authoredDate, summary: range.commit.headline)
            let run = BlameRun(commit: commit, lines: range.lines.lowerBound..<(range.lines.upperBound + 1), path: path)
            for line in range.lines where line >= 1 && line <= owners.count {
                owners[line - 1] = run
            }
        }
        return owners
    }

    /// GitHub's own ages, by commit ID.
    var ages: [String: Int] {
        Dictionary(ranges.map { ($0.commit.id, $0.age) }, uniquingKeysWith: { first, _ in first })
    }

    var pullRequests: [String: CommitPullRequest] {
        Dictionary(ranges.compactMap { range in range.commit.pullRequest.map { (range.commit.id, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}
