import AppState
import GitEngine
import SwiftUI

/// A linked repository: what it is, and its history a page at a time.
struct RepositoryView: View {
    let store: RepositoryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RepositoryHeader(repository: store.repository, info: store.info, isLoading: store.isLoading)
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 12)
            Rectangle().fill(Theme.border).frame(height: 1)
            history
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.canvas)
        .navigationTitle(store.repository.name)
        .task {
            if store.info == nil {
                await store.load()
            }
        }
    }

    @ViewBuilder private var history: some View {
        if let error = store.error, store.commits.isEmpty {
            ProblemNote(message: error, command: nil)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if store.info == nil {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.commits.isEmpty {
            Text("No commits yet")
                .font(Theme.heading(18))
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(store.commits) { commit in
                CommitRow(commit: commit)
                    .onAppear {
                        if commit.id == store.commits.last?.id {
                            Task { await store.loadMore() }
                        }
                    }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }
}

struct RepositoryHeader: View {
    let repository: Repository
    let info: RepositoryInfo?
    let isLoading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(repository.name)
                    .font(Theme.display(24))
                    .foregroundStyle(Theme.text)
                Spacer()
                if isLoading {
                    ProgressView().controlSize(.small)
                }
            }
            Text(repository.path)
                .font(.caption.monospaced())
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            if let info {
                HStack(spacing: 6) {
                    HeadPill(head: info.head)
                    if let gitHub = info.gitHub {
                        Pill(gitHub.host == "github.com" ? gitHub.fullName : "\(gitHub.host)/\(gitHub.fullName)", systemImage: "link", color: Theme.info)
                    }
                    if info.repository.isBare {
                        Pill("Bare", color: Theme.textTertiary)
                    }
                    if info.objectFormat != "sha1" {
                        Pill(info.objectFormat.uppercased(), color: Theme.textTertiary)
                    }
                }
            }
        }
    }
}

struct HeadPill: View {
    let head: RepositoryInfo.Head

    var body: some View {
        switch head {
        case .branch(let name): Pill(name, systemImage: "arrow.triangle.branch", color: Theme.accentStrong)
        case .unborn(let name): Pill("\(name), no commits yet", systemImage: "arrow.triangle.branch", color: Theme.textTertiary)
        case .detached(let id): Pill("Detached at \(id.prefix(7))", systemImage: "scope", color: Theme.warning)
        }
    }
}

/// One commit: its refs and subject, then the short ID, author and age.
struct CommitRow: View {
    let commit: Commit

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                ForEach(commit.refs, id: \.self) { RefPill(ref: $0) }
                Text(commit.subject)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                Text(commit.shortID).font(.caption.monospaced())
                Text("·")
                Text(commit.authorName)
                Text("·")
                Text(commit.authorDate.formatted(.relative(presentation: .named)))
            }
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)
            .lineLimit(1)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

struct RefPill: View {
    let ref: Ref

    var body: some View {
        switch ref.kind {
        case .head: Pill("HEAD", systemImage: "scope", color: Theme.warning)
        case .branch: Pill(ref.name, systemImage: ref.isHead ? "checkmark" : "arrow.triangle.branch", color: Theme.accentStrong)
        case .remoteBranch: Pill(ref.name, systemImage: "cloud", color: Theme.info)
        case .tag: Pill(ref.name, systemImage: "tag", color: Theme.success)
        }
    }
}
