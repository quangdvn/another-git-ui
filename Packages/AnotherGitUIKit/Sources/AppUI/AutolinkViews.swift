import AppState
import GitEngine
import GitHubAPI
import SwiftUI

/// What the links in commit messages need (M7): the repository's parser and lookups, and what a click on a commit or a
/// number does. Equal while they find the same links, so rows aren't drawn again for nothing.
struct AutolinkContext: Equatable {
    let store: RepositoryStore
    let linker: Autolinker
    /// Selects the commit in the graph.
    let openCommit: @MainActor (String) -> Void
    /// Opens one of the repository's pull requests in the app, anything else on GitHub.
    let openReference: @MainActor (IssueReference) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.store === rhs.store && lhs.linker == rhs.linker
    }

    /// What a row's menu offers for its subject's links, which VoiceOver gets as the row's actions.
    func menuItems(for text: String) -> [RowMenuItem] {
        linker.links(in: text).map { match in
            switch match.link {
            case .reference(let reference):
                RowMenuItem(title: "Open \(Self.label(reference, in: linker.repository))") { openReference(reference) }
            case .commit(let id):
                RowMenuItem(title: "Go to Commit \(id.prefix(7))") { openCommit(id) }
            case .url(let url):
                RowMenuItem(title: "Open \(url.host() ?? url.absoluteString)") { NSWorkspace.shared.open(url) }
            }
        }
    }

    /// `#12` for the repository's own, `owner/name#12` for another's.
    nonisolated static func label(_ reference: IssueReference, in repository: GitHubRepository?) -> String {
        reference.isIn(repository) ? "#\(reference.number)" : "\(reference.owner)/\(reference.name)#\(reference.number)"
    }
}

extension EnvironmentValues {
    @Entry var autolinks: AutolinkContext?
}

/// A commit message whose issue and pull request numbers, commit IDs and URLs are links (M7). A commit is selected in
/// the graph, a URL opens in the browser, and a number opens as `openReference` does, or, in the commit detail, shows
/// its title and state in a popover first.
struct AutolinkedText: View {
    let text: String
    /// The commit detail's message: its numbers are looked up as it shows, and a click shows a popover. A row keeps to
    /// the text, since every modifier costs while the graph scrolls.
    var showsReferences = false
    @Environment(\.autolinks) private var autolinks
    @State private var shown: IssueReference?

    /// Links carry their place in the list under this scheme, so a click comes back here rather than to the system.
    nonisolated static let scheme = "agui-autolink"

    var body: some View {
        if let autolinks, case let links = autolinks.linker.links(in: text), !links.isEmpty {
            let linked = Text(Self.attributed(text, links))
                .tint(Theme.accentStrong)
                .environment(\.openURL, OpenURLAction { url in handle(url, links, autolinks) })
                // A new text when the links change, such as after a pattern is added in Settings: the same words with
                // other links kept their old links for accessibility, whose numbers then led to the wrong ones.
                .id(links)
            if showsReferences {
                linked
                    .popover(item: $shown, arrowEdge: .bottom) { reference in
                        ReferencePopover(reference: reference, repository: autolinks.linker.repository, lookup: autolinks.store.references[reference]) {
                            shown = nil
                            autolinks.openReference(reference)
                        }
                        .task { autolinks.store.lookUp([reference]) }
                    }
                    .task(id: text) {
                        autolinks.store.lookUp(links.compactMap { if case .reference(let reference) = $0.link { reference } else { nil } })
                    }
            } else {
                linked
            }
        } else {
            Text(text)
        }
    }

    nonisolated static func attributed(_ text: String, _ links: [AutolinkMatch]) -> AttributedString {
        var result = AttributedString()
        var cursor = text.startIndex
        for (index, match) in links.enumerated() {
            result += AttributedString(text[cursor..<match.range.lowerBound])
            var link = AttributedString(text[match.range])
            link.link = URL(string: "\(scheme)://\(index)")
            result += link
            cursor = match.range.upperBound
        }
        result += AttributedString(text[cursor...])
        return result
    }

    private func handle(_ url: URL, _ links: [AutolinkMatch], _ autolinks: AutolinkContext) -> OpenURLAction.Result {
        guard url.scheme == Self.scheme, let index = url.host().flatMap(Int.init), links.indices.contains(index) else { return .systemAction }
        switch links[index].link {
        case .reference(let reference):
            if showsReferences {
                shown = reference
            } else {
                autolinks.openReference(reference)
            }
        case .commit(let id):
            autolinks.openCommit(id)
        case .url(let url):
            return .systemAction(url)
        }
        return .handled
    }
}

/// An issue's or pull request's title and state, and a button that opens it: a pull request of the repository in the
/// app, anything else on GitHub (M7).
struct ReferencePopover: View {
    let reference: IssueReference
    let repository: GitHubRepository?
    let lookup: ReferenceLookup?
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: Self.systemImage(summary))
                    .foregroundStyle(summary.map { Self.color($0) } ?? Theme.textTertiary)
                Text(Self.kind(summary) + " " + AutolinkContext.label(reference, in: repository))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                if let summary {
                    Pill(Self.state(summary), color: Self.color(summary))
                }
            }
            switch lookup {
            case .found(let summary):
                Text(summary.title)
                    .font(Theme.heading(16))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            case .missing:
                Text(verbatim: "No issue or pull request #\(reference.number) that this repository's account can see.")
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(let message):
                ProblemNote(message: message, command: nil)
            case .loading, nil:
                ProgressView()
                    .controlSize(.small)
            }
            Button(isInApp ? "Open in Another Git UI" : "Open on GitHub", systemImage: isInApp ? "arrow.right.circle" : "arrow.up.right.square", action: open)
                .buttonStyle(.glassProminent)
                .tint(Theme.accentStrong)
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }

    private var summary: ReferenceSummary? {
        if case .found(let summary) = lookup { summary } else { nil }
    }

    /// One of the repository's pull requests, or perhaps one while the lookup is under way.
    private var isInApp: Bool {
        reference.isIn(repository) && summary?.kind != .issue
    }

    nonisolated static func kind(_ summary: ReferenceSummary?) -> String {
        switch summary?.kind {
        case .issue: "Issue"
        case .pullRequest: "Pull request"
        case nil: ""
        }
    }

    nonisolated static func state(_ summary: ReferenceSummary) -> String {
        switch summary.state {
        case .open: "Open"
        case .draft: "Draft"
        case .merged: "Merged"
        case .closed: "Closed"
        }
    }

    static func systemImage(_ summary: ReferenceSummary?) -> String {
        switch (summary?.kind, summary?.state) {
        case (.issue, .closed?): "checkmark.circle"
        case (.issue, _): "smallcircle.filled.circle"
        case (.pullRequest, .merged?): "arrow.triangle.merge"
        case (.pullRequest, .draft?): "pencil"
        case (.pullRequest, .closed?): "xmark"
        case (.pullRequest, _): "arrow.triangle.pull"
        case (nil, _): "number"
        }
    }

    static func color(_ summary: ReferenceSummary) -> Color {
        switch summary.state {
        case .open: Theme.success
        case .draft: Theme.textTertiary
        case .merged: Theme.info
        case .closed: summary.kind == .issue ? Theme.info : Theme.danger
        }
    }
}
