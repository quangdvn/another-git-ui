import AppKit
import AppState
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

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("Go to…") {
                // Brings the window back if it was closed; the menu-bar extra keeps the app running.
                openWindow(id: WindowID.main)
                model.togglePalette()
            }
            .keyboardShortcut("k")
        }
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
            List(selection: $navigation.sidebar) {
                Section("Inbox") {
                    ForEach(InboxSection.allCases) { section in
                        Label(section.title, systemImage: section.systemImage)
                            .badge(model.inbox?.inbox?[section].totalCount ?? 0)
                            .tag(SidebarItem.inbox(section))
                    }
                }
                Section("Repositories") {
                    ForEach(model.repositories.repositories, id: \.self) { repository in
                        Label(repository.name, systemImage: repository.isBare ? "shippingbox" : "folder")
                            .tag(SidebarItem.repository(repository))
                            .help(repository.path)
                            .contextMenu {
                                Button("Show in Finder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: repository.path)])
                                }
                                Button("Remove from List") { unlink(repository) }
                            }
                    }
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
                Section {
                    Label("Setup", systemImage: "checklist")
                        .tag(SidebarItem.setup)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
            .dropDestination(for: URL.self) { urls, _ in
                urls.forEach(add)
                return !urls.isEmpty
            }
        } detail: {
            detail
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
        .alert("Add this repository?", isPresented: $confirmsLinkedFolder, presenting: linkedFolder) { folder in
            Button("Add Repository") { add(URL(fileURLWithPath: folder)) }
            Button("Cancel", role: .cancel) {}
        } message: { folder in
            Text("A link asked to open \(folder). Another Git UI will read its history with git.")
        }
        .alert("Couldn't open the link", isPresented: $showsLinkError, presenting: linkError) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .tint(Theme.accentStrong)
        .frame(minWidth: 820, minHeight: 540)
        .onAppear { uiLog.notice("window: appeared") }
    }

    @ViewBuilder private var detail: some View {
        switch model.navigation.sidebar {
        case .inbox(let section):
            if let store = model.inbox {
                InboxSplitView(model: model, store: store, section: section)
            } else {
                NoAccountView { model.navigation.sidebar = .setup }
            }
        case .repository(let repository):
            RepositoryView(store: model.repository(repository))
                .id(repository)
        case .pullRequest(let summary):
            if let store = model.pullRequest(summary) {
                PullRequestDetailView(store: store, model: model)
                    .id(summary.id)
            } else {
                NoAccountView { model.navigation.sidebar = .setup }
            }
        case .setup, nil:
            SetupCheckView(store: model.setup) {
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
        }
    }

    private func refresh() {
        Task {
            switch model.navigation.sidebar {
            case .inbox where model.inbox != nil:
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
                confirmsLinkedFolder = true
            case .failed(let message):
                linkError = message
                showsLinkError = true
            }
        }
    }

    private func add(_ url: URL) {
        Task {
            if let repository = await model.repositories.add(url) {
                model.navigation.sidebar = .repository(repository)
            } else {
                showsAddError = true
            }
        }
    }

    private func unlink(_ repository: Repository) {
        if model.navigation.sidebar == .repository(repository) {
            model.navigation.sidebar = .inbox(.reviewRequested)
        }
        model.unlink(repository)
    }
}

/// Chooses which gh account the app shows. gh's own active account doesn't change.
struct AccountPicker: View {
    let model: AppModel

    var body: some View {
        if !model.accounts.accounts.isEmpty {
            Menu {
                ForEach(model.accounts.accounts) { account in
                    Button {
                        Task { await model.select(account.id) }
                    } label: {
                        if account.id == model.accounts.selection {
                            Label(account.id.description, systemImage: "checkmark")
                        } else {
                            Text(account.id.description)
                        }
                    }
                }
            } label: {
                Label(model.accounts.selection?.login ?? "Account", systemImage: "person.crop.circle")
            }
            .help("Switch the account shown here (gh's active account doesn't change)")
        }
    }
}
