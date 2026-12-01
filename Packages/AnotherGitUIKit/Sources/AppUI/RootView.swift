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

/// The main window: a glass sidebar (system chrome) beside Claude-style content.
public struct RootView: View {
    private let model: AppModel
    @State private var selection: SidebarItem? = .inbox(.reviewRequested)
    @State private var isAddingRepository = false
    @State private var showsAddError = false

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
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
        // A folder dropped on the Dock icon, or `open -a "Another Git UI" <folder>`.
        .onOpenURL { url in
            if url.isFileURL {
                add(url)
            }
        }
        .toolbar {
            ToolbarItemGroup {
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
        .tint(Theme.accentStrong)
        .frame(minWidth: 820, minHeight: 540)
        .onAppear { uiLog.notice("window: appeared") }
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .inbox(let section):
            if let store = model.inbox {
                InboxSplitView(model: model, store: store, section: section)
            } else {
                NoAccountView { selection = .setup }
            }
        case .repository(let repository):
            RepositoryView(store: model.repository(repository))
                .id(repository)
        case .setup, nil:
            SetupCheckView(store: model.setup) {
                Task { await model.check() }
            }
        }
    }

    private func refresh() {
        Task {
            switch selection {
            case .inbox where model.inbox != nil:
                await model.inbox?.refresh()
            case .repository(let repository):
                await model.repository(repository).load()
            default:
                await model.check()
            }
        }
    }

    private func add(_ url: URL) {
        Task {
            if let repository = await model.repositories.add(url) {
                selection = .repository(repository)
            } else {
                showsAddError = true
            }
        }
    }

    private func unlink(_ repository: Repository) {
        if selection == .repository(repository) {
            selection = .inbox(.reviewRequested)
        }
        model.unlink(repository)
    }
}

enum SidebarItem: Hashable {
    case inbox(InboxSection)
    case repository(Repository)
    case setup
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
