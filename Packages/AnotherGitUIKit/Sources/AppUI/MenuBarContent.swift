import AppKit
import AppState
import GitHubAPI
import SwiftUI

/// The menu-bar extra's menu: open review requests first, then app commands.
public struct MenuBarContent: View {
    private let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        if let reviews = model.inbox?.inbox?[.reviewRequested] {
            Text(reviews.totalCount == 1 ? "1 review request" : "\(reviews.totalCount) review requests")
            ForEach(reviews.pullRequests.prefix(5)) { pullRequest in
                Button {
                    openURL(pullRequest.url)
                } label: {
                    Text(verbatim: "\(pullRequest.repository) #\(pullRequest.number): \(pullRequest.title)")
                }
            }
            Divider()
        }
        Button("Open Another Git UI") {
            openWindow(id: WindowID.main)
            NSApp.activate()
        }
        SettingsLink {
            Text("Settings…")
        }
        Divider()
        Button("Quit Another Git UI") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

/// The menu-bar icon, with the number of open review requests beside it.
public struct MenuBarLabel: View {
    private let model: AppModel
    private let hotKey: HotKeyController?
    @Environment(\.openWindow) private var openWindow

    public init(model: AppModel, hotKey: HotKeyController? = nil) {
        self.model = model
        self.hotKey = hotKey
    }

    public var body: some View {
        let count = model.inbox?.inbox?[.reviewRequested].totalCount ?? 0
        Group {
            if count > 0 {
                Label("\(count)", systemImage: "arrow.triangle.pull")
                    .labelStyle(.titleAndIcon)
            } else {
                Image(systemName: "arrow.triangle.pull")
            }
        }
        .onChange(of: count, initial: true) {
            uiLog.notice("menu-bar: reviewRequested=\(count, privacy: .public)")
        }
        // The label is there for the app's lifetime, so the hot key and App Intents can reopen a closed window through it.
        .onAppear {
            let openWindow = openWindow
            hotKey?.openMainWindow = { openWindow(id: WindowID.main) }
            model.openMainWindow = { openWindow(id: WindowID.main) }
        }
    }
}
