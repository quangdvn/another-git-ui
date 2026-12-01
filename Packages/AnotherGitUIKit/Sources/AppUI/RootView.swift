import AppState
import GitHubAPI
import os
import SwiftUI

let uiLog = Logger(subsystem: "io.github.quangdvn.AnotherGitUI", category: "AppUI")

public enum WindowID {
    public static let main = "main"
}

/// The main window: a glass sidebar (system chrome) beside Claude-style content.
public struct RootView: View {
    private let model: AppModel
    @State private var selection: SidebarItem? = .inbox(.reviewRequested)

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
                Section {
                    Label("Setup", systemImage: "checklist")
                        .tag(SidebarItem.setup)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
        } detail: {
            detail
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
        case .setup, nil:
            SetupCheckView(store: model.setup) {
                Task { await model.check() }
            }
        }
    }

    private func refresh() {
        Task {
            if case .inbox = selection, let inbox = model.inbox {
                await inbox.refresh()
            } else {
                await model.check()
            }
        }
    }
}

enum SidebarItem: Hashable {
    case inbox(InboxSection)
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
