import AppKit
import AppState
import GHAuth
import GitEngine
import GitHubAPI
import os
import SwiftUI
import UniformTypeIdentifiers

let uiLog = Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "AppUI")

public enum WindowID {
    public static let main = "main"
}

/// Menu commands for the main window.
public struct AppCommands: Commands {
    private let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    /// The list-and-detail screen in front, if any (CR-10).
    @FocusedBinding(\.paneFocus) private var paneFocus
    /// The shown repository's history search (M8).
    @FocusedValue(\.searchHistory) private var searchHistory

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some Commands {
        CommandGroup(after: .sidebar) {
            paneItem(.both, key: "0")
            paneItem(.list, key: "1")
            paneItem(.detail, key: "2")
            Divider()
            Button("Go to…") {
                // Brings the window back if it was closed; the menu-bar extra keeps the app running.
                openWindow(id: WindowID.main)
                model.togglePalette()
            }
            .keyboardShortcut("k")
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Search History…") { searchHistory?.focus() }
                .keyboardShortcut("f")
                .disabled(searchHistory == nil)
        }
        CommandGroup(after: .appInfo) {
            // A newer public release, from the daily check (M6 step 8); it opens the release page.
            if let newer = model.updates.newer {
                Button("Another Git UI \(newer.version) Is Available…") { openURL(newer.url) }
            }
            Button("Show Walkthrough…", action: showWalkthrough)
        }
        CommandGroup(replacing: .help) {
            Button("Another Git UI Walkthrough", action: showWalkthrough)
        }
    }

    private func showWalkthrough() {
        openWindow(id: WindowID.main)
        model.showWalkthrough()
    }

    /// A View menu item that shows the screen's list, detail or both, with a checkmark on the current one.
    private func paneItem(_ option: PaneFocus, key: KeyEquivalent) -> some View {
        Toggle(option.title, isOn: Binding(get: { paneFocus == option }, set: { _ in paneFocus = option }))
            .keyboardShortcut(key, modifiers: [.command, .option])
            .disabled(paneFocus == nil)
    }
}

/// The main window: a glass sidebar (system chrome) beside Claude-style content.
public struct RootView: View {
    private let model: AppModel
    @State private var isAddingRepository = false
    @State private var showsAddError = false
    /// A folder from an `another-git-ui://repo` link that isn't linked yet.
    @State private var linkedFolder: String?
    @State private var confirmsLinkedFolder = false
    /// The link that asked to add `linkedFolder`, opened again once it's added: an editor's goes on to its file (M8).
    @State private var pendingLink: DeepLink?
    /// The sidebar's rows as of the last update the list settled on (BF-21).
    @State private var settledRows: SidebarRows?
    @State private var linkError: String?
    @State private var showsLinkError = false
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        @Bindable var navigation = model.navigation
        NavigationSplitView {
            List(selection: sidebarSelection) {
                Section("Inbox") {
                    upNextRow
                    ForEach(InboxSection.allCases) { section in
                        let count = model.inbox?.inbox?[section].totalCount ?? 0
                        Label(section.title, systemImage: section.systemImage)
                            .badge(count)
                            // A sidebar row takes its title from its text's value, which the badge fills with the count.
                            // One text that says both keeps the section's name first (BF-14).
                            .accessibilityRepresentation {
                                Text(verbatim: count > 0 ? "\(section.title), \(count)" : section.title)
                            }
                            .tag(SidebarItem.inbox(section))
                    }
                }
                Section("Repositories") {
                    repositoryRows
                    addRepositoryButton
                }
                Section("GitHub CLI") {
                    Label("Setup", systemImage: "checklist")
                        .tag(SidebarItem.setup)
                }
            }
            .onChange(of: sidebarRows, initial: true, settle)
            .navigationSplitViewColumnWidth(min: SplitWidths.sidebar, ideal: 220, max: SplitWidths.sidebarMax)
            // A bar, not a plain inset, so rows passing under it fade as they do under the toolbar (BF-16).
            .safeAreaBar(edge: .bottom, spacing: 0) { SidebarFooter() }
            .dropDestination(for: URL.self) { urls, _ in
                urls.forEach { add($0) }
                return !urls.isEmpty
            }
        } detail: {
            detail
                // The content splits' smallest size, so the split view shrinks the sidebar instead of overflowing.
                .navigationSplitViewColumnWidth(min: SplitWidths.content, ideal: 900)
        }
        .overlay(alignment: .top) {
            ZStack(alignment: .top) {
                if navigation.isPaletteShown {
                    // A click outside the palette closes it.
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture { navigation.isPaletteShown = false }
                    CommandPaletteView(store: model.palette, onChoose: run) {
                        navigation.isPaletteShown = false
                    }
                    .padding(.top, 64)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
            }
            // Only the palette animates, not the page it opens.
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: navigation.isPaletteShown)
        }
        // A folder dropped on the Dock icon, or `open -a "Another Git UI" <folder>`.
        .onOpenURL { url in
            if url.isFileURL {
                add(url)
            } else {
                open(url)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button(action: model.togglePalette) {
                    Label("Go to…", systemImage: "magnifyingglass")
                }
                .help("Search pull requests, repositories and commands (⌘K)")
                AccountPicker(model: model)
                Button(action: refresh) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                .help("Refresh (⌘R)")
            }
        }
        .fileImporter(isPresented: $isAddingRepository, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                add(url)
            }
        }
        .alert("Couldn't add the repository", isPresented: $showsAddError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.repositories.addError ?? "")
        }
        .alert("Add this repository?", isPresented: $confirmsLinkedFolder, presenting: linkedFolder, actions: linkedFolderActions) { folder in
            Text("A link asked to open \(folder). Another Git UI will read its history with git.")
        }
        .alert("gh didn't switch accounts", isPresented: Binding(get: { model.accountSwitchError != nil }, set: { if !$0 { model.clearAccountSwitchError() } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Another Git UI shows the account you picked, but gh's active account stays as it was. \(model.accountSwitchError ?? "")")
        }
        .sheet(isPresented: Binding(get: { model.isWalkthroughShown }, set: { if !$0 { model.finishWalkthrough() } })) {
            WalkthroughView(onFinish: model.finishWalkthrough)
        }
        .alert("Couldn't open the link", isPresented: $showsLinkError, presenting: linkError) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .tint(Theme.accentStrong)
        .frame(minWidth: SplitWidths.window, minHeight: 540)
        .background(ToolTipsWhenInactive())
        .onAppear { uiLog.notice("window: appeared") }
    }

    private var sidebarRows: SidebarRows {
        SidebarRows(isGrouping: model.isGroupingRepositories, pinned: model.repositories.pinned, groups: model.repositoryGroups)
    }

    /// The list's selection (BF-21). A repository selected in the update that changes the rows, as the place restored
    /// at launch is when the groups replace the loading row, throws the outline's rows out of step: from it down,
    /// they're drawn a row too low. So until the list has settled on the new rows, it's shown no repository selected,
    /// and its own changes are ignored. The turn after, it gets the selection, as from a click. The content shown reads
    /// the selection itself, so it doesn't change meanwhile.
    private var sidebarSelection: Binding<SidebarItem?> {
        Binding {
            Self.shownSelection(model.navigation.sidebar, rows: sidebarRows, settled: settledRows)
        } set: { item in
            guard sidebarRows == settledRows else { return }
            model.navigation.sidebar = item
        }
    }

    /// What the list shows selected: a repository only once the rows it's among have settled; anything else at once.
    static func shownSelection(_ selection: SidebarItem?, rows: SidebarRows, settled: SidebarRows?) -> SidebarItem? {
        if case .repository = selection, rows != settled {
            return nil
        }
        return selection
    }

    private func settle(_: SidebarRows, _ rows: SidebarRows) {
        Task { settledRows = rows }
    }

    /// Pinned repositories first (CR-06), then the others grouped by the account they belong to (CR-03). Each group folds
    /// away, the groups keep a fixed order, and the shown account's stands out (CR-05). At launch, one row stands in for
    /// them until every repository's account is worked out (BF-18); one added later is listed without a group until then.
    @ViewBuilder private var repositoryRows: some View {
        if model.isGroupingRepositories && !model.repositories.repositories.isEmpty {
            RepositoriesLoadingRow()
        } else {
            groupedRepositoryRows
        }
    }

    @ViewBuilder private var groupedRepositoryRows: some View {
        ForEach(model.repositories.pinned, id: \.self) { repositoryRow($0) }
            .dropDestination(for: RepositoryDrag.self) { drop($0, on: .pinned, at: $1) }
        ForEach(model.repositoryGroups) { group in
            if group.kind == .pending {
                ForEach(group.repositories, id: \.self) { repositoryRow($0) }
                    .dropDestination(for: RepositoryDrag.self) { drop($0, on: .group(group.kind), at: $1) }
            } else {
                DisclosureGroup(isExpanded: expansion(of: group.kind)) {
                    ForEach(group.repositories, id: \.self) { repositoryRow($0) }
                        .dropDestination(for: RepositoryDrag.self) { drop($0, on: .group(group.kind), at: $1) }
                } label: {
                    if case .account(let account) = group.kind {
                        RepositoryGroupHeader(kind: group.kind, avatarURL: model.accounts.avatars[account], isShown: account == model.accounts.selection,
                                              count: group.repositories.count)
                    } else {
                        RepositoryGroupHeader(kind: group.kind, avatarURL: nil, count: group.repositories.count)
                    }
                }
            }
        }
    }

    /// A repository row dropped in the sidebar (CR-07). Drops that can't work beep, as elsewhere on the Mac.
    private func drop(_ items: [RepositoryDrag], on destination: RepositoryDropTarget, at index: Int) {
        guard let path = items.first?.path, let repository = model.repositories.repositories.first(where: { $0.path == path }),
              model.canMove(repository, to: destination) else {
            NSSound.beep()
            return
        }
        Task { await model.move(repository, to: destination, at: index) }
    }

    private func expansion(of group: RepositoryGroup.Kind) -> Binding<Bool> {
        Binding { !model.repositories.isCollapsed(group) } set: { model.repositories.setCollapsed(!$0, group) }
    }

    private func repositoryRow(_ repository: Repository) -> some View {
        let isPinned = model.repositories.isPinned(repository)
        let account = isPinned ? model.repositoryAccounts.account(for: repository) : nil
        let togglePin = { model.repositories.setPinned(!isPinned, repository) }
        return RepositoryRow(repository: repository, isPinned: isPinned, account: account,
                             avatarURL: account.flatMap { model.accounts.avatars[$0] }, togglePin: togglePin)
            .tag(SidebarItem.repository(repository))
            .contextMenu {
                Button(isPinned ? "Unpin" : "Pin to Top", action: togglePin)
                Divider()
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: repository.path)])
                }
                RepositoryAccountMenu(model: model, repository: repository)
                Button("Remove from List") { unlink(repository) }
            }
            .draggable(RepositoryDrag(path: repository.path))
    }

    /// Up Next's row, counting what waits on the viewer (M9).
    private var upNextRow: some View {
        let count = model.inbox?.upNext.waitingOnViewer ?? 0
        return Label(UpNextView.title, systemImage: UpNextView.systemImage)
            .badge(count)
            .accessibilityRepresentation {
                Text(verbatim: count > 0 ? "\(UpNextView.title), \(count)" : UpNextView.title)
            }
            .help("Your open pull requests and review requests, ranked by what's blocking someone")
            .tag(SidebarItem.upNext)
    }

    private var addRepositoryButton: some View {
        Button {
            isAddingRepository = true
        } label: {
            Label("Add Repository…", systemImage: "plus")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.textSecondary)
        .keyboardShortcut("o")
        .help("Add a local repository (⌘O), or drop its folder here")
    }

    @ViewBuilder private var detail: some View {
        switch model.navigation.sidebar {
        case .upNext:
            if let store = model.inbox {
                UpNextSplitView(model: model, store: store)
            } else {
                NoAccountView { model.navigation.sidebar = .setup }
            }
        case .inbox(let section):
            if let store = model.inbox {
                InboxSplitView(model: model, store: store, section: section)
            } else {
                NoAccountView { model.navigation.sidebar = .setup }
            }
        case .repository(let repository):
            RepositoryView(store: model.repository(repository), account: RepositoryAccountChip(
                state: model.repositoryAccounts.states[repository],
                avatarURL: model.repositoryAccounts.account(for: repository).flatMap { model.accounts.avatars[$0] },
                accounts: model.accounts.accounts.map(\.id),
                choose: { account in Task { await model.chooseAccount(account, for: repository) } }
            ), openPullRequest: { number in await model.openPullRequest(number, in: repository) })
            .id(repository)
        case .pullRequest(let summary):
            if let store = model.pullRequest(summary) {
                PullRequestDetailView(store: store, model: model)
                    .id(summary.id)
            } else {
                NoAccountView { model.navigation.sidebar = .setup }
            }
        case .setup, nil:
            SetupCheckView(store: model.setup, avatars: model.accounts.avatars) {
                Task { await model.check() }
            }
        }
    }

    /// Goes to or runs what was chosen in the palette.
    private func run(_ item: PaletteItem) {
        let navigation = model.navigation
        navigation.isPaletteShown = false
        switch item.action {
        case .pullRequest(let pullRequest, let section):
            navigation.show(pullRequest.id, in: section)
        case .repository(let repository):
            navigation.sidebar = .repository(repository)
        case .command(.showUpNext):
            navigation.sidebar = .upNext
        case .command(.showSection(let section)):
            navigation.sidebar = .inbox(section)
        case .command(.addRepository):
            isAddingRepository = true
        case .command(.refresh):
            refresh()
        case .command(.setup):
            navigation.sidebar = .setup
        case .command(.settings):
            openSettings()
        case .command(.switchAccount(let account)):
            Task { await model.select(account) }
        case .git(let repository, let target):
            navigation.sidebar = .repository(repository)
            model.repository(repository).request(target)
        }
    }

    private func refresh() {
        Task {
            switch model.navigation.sidebar {
            case .upNext where model.inbox != nil, .inbox where model.inbox != nil:
                await model.inbox?.refresh()
            case .repository(let repository):
                await model.repository(repository).load()
            case .pullRequest(let summary):
                await model.pullRequest(summary)?.load()
            default:
                await model.check()
            }
        }
    }

    /// An `another-git-ui://` link, from a browser, a script or `open`.
    private func open(_ url: URL) {
        guard let link = DeepLink(url: url) else {
            linkError = "Another Git UI doesn't know the link \(url.absoluteString)."
            showsLinkError = true
            return
        }
        Task {
            switch await model.open(link) {
            case .opened:
                break
            case .confirmRepository(let path):
                linkedFolder = path
                pendingLink = link
                confirmsLinkedFolder = true
            case .failed(let message):
                linkError = message
                showsLinkError = true
            }
        }
    }

    @ViewBuilder private func linkedFolderActions(_ folder: String) -> some View {
        Button("Add Repository") { add(URL(fileURLWithPath: folder), then: pendingLink) }
        Button("Cancel", role: .cancel) { pendingLink = nil }
    }

    private func add(_ url: URL, then link: DeepLink? = nil) {
        pendingLink = nil
        Task {
            if let repository = await model.repositories.add(url) {
                model.navigation.sidebar = .repository(repository)
                if let link, case .failed(let message) = await model.open(link) {
                    linkError = message
                    showsLinkError = true
                }
                await model.refreshRepositoryAccounts([repository])
            } else {
                showsAddError = true
            }
        }
    }

    private func unlink(_ repository: Repository) {
        if model.navigation.sidebar == .repository(repository) {
            model.navigation.sidebar = .upNext
        }
        model.unlink(repository)
    }
}

/// The sidebar's repository rows (BF-21): pinned ones, each group's, and whether they're still being grouped.
struct SidebarRows: Equatable {
    var isGrouping: Bool
    var pinned: [Repository]
    var groups: [RepositoryGroup]
}

/// A repository in the sidebar. Hovering shows a pin button. A pinned repository sits outside its account's group, so it
/// shows the account's avatar, and a filled pin that unpins it (CR-06).
struct RepositoryRow: View {
    let repository: Repository
    let isPinned: Bool
    let account: AccountID?
    let avatarURL: URL?
    let togglePin: () -> Void
    @State private var isHovering = false
    private let avatars = AvatarImages.shared

    var body: some View {
        HStack(spacing: 6) {
            Label(repository.name, systemImage: repository.isBare ? "shippingbox" : "folder")
                .lineLimit(1)
                .truncationMode(.middle)
                // On the name only, so the pin button keeps its own tooltip (BF-08).
                .help(repository.path)
            Spacer(minLength: 4)
            if let account {
                Group {
                    if let image = avatars.image(for: avatarURL, size: 14) {
                        Image(nsImage: image)
                    } else {
                        Monogram(text: account.login, size: 14)
                    }
                }
                .help("Uses \(account.login)")
                .accessibilityHidden(true)
            }
            if isPinned || isHovering {
                Button(action: togglePin) {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textSecondary)
                .help(isPinned ? "Unpin, moving it back to its group" : "Pin to the top of the sidebar")
                .accessibilityLabel(isPinned ? "Unpin" : "Pin to Top")
            }
        }
        .onHover { isHovering = $0 }
        .accessibilityAction(named: isPinned ? "Unpin" : "Pin to Top", togglePin)
    }
}

/// A repository row being dragged within the sidebar (CR-07). Its type is the app's own, so a drop elsewhere ignores it.
struct RepositoryDrag: Codable, Transferable {
    let path: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .anotherGitUIRepository)
    }
}

extension UTType {
    /// Declared in the app's Info.plist (`UTExportedTypeDeclarations`).
    static let anotherGitUIRepository = UTType(exportedAs: "io.github.quangdvn.AnotherGitUI.repository")
}
